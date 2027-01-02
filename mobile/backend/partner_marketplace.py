"""Partner verification, Store 1 km discovery, 120s alarm fallback, and two-stage Razorpay escrow."""

import datetime
import hmac
import hashlib
import json
import math
import secrets
import threading
import time
from flask import Blueprint, jsonify, request

partner_bp = Blueprint('partner_marketplace', __name__)

# Vehicle type -> unlocked task categories
VEHICLE_CATEGORY_MAP = {
    'bike': {'delivery', 'grocery', 'groceries', 'shopping'},
    'auto': {'delivery', 'grocery', 'groceries', 'shopping', 'moving', 'moving_packing'},
    'car': {'delivery', 'grocery', 'groceries', 'shopping', 'driving'},
    'tempo': {'delivery', 'grocery', 'groceries', 'shopping', 'moving', 'moving_packing', 'driving'},
}

VEHICLE_CATEGORIES_SET = {
    'delivery', 'grocery', 'groceries', 'shopping', 'moving', 'moving_packing', 'driving'
}

# Home & Repair categories requiring KYC + Physical Onboarding + Per-Skill Verification
SKILL_GATED_CATEGORIES = {
    'cleaning', 'cooking', 'laundry', 'household', 'plumbing', 'electrician',
    'electrical', 'carpentry', 'painting', 'repair', 'home', 'gardening',
    'pet_care', 'child_care', 'babysitting', 'elder_care', 'tech_support', 'beauty',
}

SKILL_ALIASES = {
    'electrician': {'electrician', 'electrical'},
    'electrical': {'electrician', 'electrical'},
    'plumbing': {'plumbing', 'plumber'},
    'plumber': {'plumbing', 'plumber'},
    'carpentry': {'carpentry', 'carpenter'},
    'carpenter': {'carpentry', 'carpenter'},
    'cleaning': {'cleaning', 'clean'},
    'cooking': {'cooking', 'cook'},
    'painting': {'painting', 'painter'},
    'pet_care': {'pet_care', 'pet care'},
    'child_care': {'child_care', 'child care', 'babysitting'},
    'elder_care': {'elder_care', 'elder care'},
    'repair': {'repair', 'home_repair', 'ac_repair', 'appliance_repair'},
    'ac_repair': {'ac_repair', 'repair'},
    'tech_support': {'tech_support', 'tech support'},
    'gardening': {'gardening'},
    'laundry': {'laundry'},
    'household': {'household'},
    'beauty': {'beauty'},
}

MAX_STORE_RADIUS_KM = 1.0
STORE_OFFER_TIMEOUT_SECONDS = 120
MAX_STORE_FALLBACK_ATTEMPTS = 3
PARTNER_COMMISSION_RATE = 0.12
POSTER_PLATFORM_FEE = 12.0
AUTO_RELEASE_HOURS = 24


def normalize_vehicle_category(vehicle_type: str) -> str:
    """Normalize human vehicle label into 'bike' | 'auto' | 'car' | 'tempo'."""
    v = (vehicle_type or '').strip().lower()
    if any(k in v for k in ('two', 'bike', 'scooty', 'scooter', 'motorcycle')):
        return 'bike'
    if any(k in v for k in ('three', 'auto', 'rickshaw')):
        return 'auto'
    if any(k in v for k in ('tempo', 'truck', 'commercial', 'pickup', 'van')):
        return 'tempo'
    if any(k in v for k in ('four', 'car', 'taxi')):
        return 'car'
    return 'bike'


def normalize_skill_slug(raw: str) -> str:
    """Normalize skill or category text to a canonical slug."""
    return (raw or '').strip().lower().replace('&', 'and').replace(' ', '_').replace('-', '_')


def haversine_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Great-circle distance in kilometers."""
    r = 6371.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lng2 - lng1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(min(1.0, math.sqrt(a)))


def _srv():
    """Late import to avoid circular import with server.py."""
    import server
    return server


def _now_iso() -> str:
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def _ensure_garage_vehicle_types_column(cursor, conn):
    try:
        cursor.execute(
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS garage_vehicle_types TEXT DEFAULT '[\"bike\",\"scooty\",\"car\"]'"
        )
        conn.commit()
    except Exception:
        try:
            conn.rollback()
        except Exception:
            pass


def _parse_garage_vehicle_types(raw) -> list:
    if isinstance(raw, list):
        vals = [str(x).strip().lower() for x in raw if str(x).strip()]
    elif isinstance(raw, str) and raw.strip():
        try:
            dec = json.loads(raw)
            vals = [str(x).strip().lower() for x in dec if str(x).strip()] if isinstance(dec, list) else []
        except Exception:
            vals = [s.strip().lower() for s in raw.split(',') if s.strip()]
    else:
        vals = []
    valid = [v for v in vals if v in ('bike', 'scooty', 'car')]
    return valid or ['bike', 'scooty', 'car']


def _skill_matches_verified(required_slug: str, verified_slugs: set) -> bool:
    req = normalize_skill_slug(required_slug)
    if req in verified_slugs:
        return True
    aliases = SKILL_ALIASES.get(req, set())
    return any(normalize_skill_slug(a) in verified_slugs for a in aliases)


def _parse_dt_utc(val):
    if not val:
        return None
    if isinstance(val, datetime):
        return val if val.tzinfo else val.replace(tzinfo=timezone.utc)
    try:
        dt = datetime.fromisoformat(str(val).replace('Z', '+00:00'))
        return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
    except Exception:
        return None


def enforce_partner_verification_24h_timeout(user_id=None):
    """Auto-reject pending Partner verification requests older than 24 hours without admin action."""
    s = _srv()
    PH = s.PH
    now = datetime.now(timezone.utc)
    cutoff = now - timedelta(hours=24)
    auto_reason = (
        'Verification automatically rejected: admin did not take action within 24 hours. '
        'Please tap Resubmit and sign in again.'
    )
    try:
        with s.get_db() as (cursor, conn):
            if user_id:
                cursor.execute(
                    f'''SELECT id, partner_category, partner_onboarding_submitted_at, joined_at,
                               physical_verification_status, vehicle_verification_status, kyc_status
                        FROM users
                        WHERE id = {PH} AND partner_onboarding_status = 'pending' ''',
                    (str(user_id),),
                )
            else:
                cursor.execute(
                    '''SELECT id, partner_category, partner_onboarding_submitted_at, joined_at,
                              physical_verification_status, vehicle_verification_status, kyc_status
                       FROM users
                       WHERE partner_onboarding_status = 'pending'
                       LIMIT 200'''
                )
            rows = [s.dict_from_row(r) for r in (cursor.fetchall() or [])]
            for u in rows:
                uid = str(u['id'])
                sub_dt = _parse_dt_utc(u.get('partner_onboarding_submitted_at'))
                if not sub_dt:
                    # Fallback to latest pending record timestamp
                    for tbl, col in [
                        ('physical_onboarding_requests', 'user_id'),
                        ('partner_vehicles', 'partner_id'),
                        ('partner_stores', 'owner_partner_id'),
                    ]:
                        try:
                            cursor.execute(
                                f"SELECT created_at FROM {tbl} WHERE CAST({col} AS VARCHAR) = {PH} ORDER BY created_at DESC LIMIT 1",
                                (uid,),
                            )
                            tr = cursor.fetchone()
                            if tr and tr[0]:
                                sub_dt = _parse_dt_utc(tr[0])
                                break
                        except Exception:
                            pass
                if not sub_dt:
                    sub_dt = _parse_dt_utc(u.get('joined_at'))
                if not sub_dt or sub_dt > cutoff:
                    continue

                now_iso = now.isoformat()
                cursor.execute(
                    f'''UPDATE users
                        SET partner_onboarding_status = 'rejected',
                            partner_onboarding_notes = {PH},
                            physical_verification_status = CASE WHEN physical_verification_status = 'pending' THEN 'rejected' ELSE physical_verification_status END,
                            physical_verification_rejected_at = CASE WHEN physical_verification_status = 'pending' THEN {PH} ELSE physical_verification_rejected_at END,
                            physical_verification_reject_reason = CASE WHEN physical_verification_status = 'pending' THEN {PH} ELSE physical_verification_reject_reason END,
                            vehicle_verification_status = CASE WHEN vehicle_verification_status = 'pending' THEN 'rejected' ELSE vehicle_verification_status END,
                            vehicle_verification_rejected_at = CASE WHEN vehicle_verification_status = 'pending' THEN {PH} ELSE vehicle_verification_rejected_at END,
                            vehicle_verification_reject_reason = CASE WHEN vehicle_verification_status = 'pending' THEN {PH} ELSE vehicle_verification_reject_reason END,
                            kyc_status = CASE WHEN kyc_status = 'pending' THEN 'rejected' ELSE kyc_status END,
                            kyc_rejected_at = CASE WHEN kyc_status = 'pending' THEN {PH} ELSE kyc_rejected_at END,
                            kyc_flag_reason = CASE WHEN kyc_status = 'pending' THEN {PH} ELSE kyc_flag_reason END
                        WHERE id = {PH}''',
                    (auto_reason, now_iso, auto_reason, now_iso, auto_reason, now_iso, auto_reason, uid),
                )
                for q_sql, q_params in [
                    (f"UPDATE physical_onboarding_requests SET status = 'rejected', notes = {PH}, updated_at = {PH} WHERE CAST(user_id AS VARCHAR) = {PH} AND status = 'pending'", (auto_reason, now_iso, uid)),
                    (f"UPDATE partner_skill_verifications SET status = 'rejected', reject_reason = {PH}, updated_at = {PH} WHERE CAST(partner_id AS VARCHAR) = {PH} AND status = 'pending'", (auto_reason, now_iso, uid)),
                    (f"UPDATE partner_vehicles SET status = 'rejected', reject_reason = {PH}, rejected_at = {PH}, updated_at = {PH} WHERE CAST(partner_id AS VARCHAR) = {PH} AND status = 'pending'", (auto_reason, now_iso, now_iso, uid)),
                    (f"UPDATE partner_stores SET reject_reason = {PH}, updated_at = {PH} WHERE CAST(owner_partner_id AS VARCHAR) = {PH} AND is_verified = FALSE AND (reject_reason IS NULL OR reject_reason = '')", (auto_reason, now_iso, uid)),
                ]:
                    try:
                        cursor.execute(q_sql, q_params)
                    except Exception:
                        pass
                try:
                    cursor.execute(
                        f'''INSERT INTO notifications (user_id, type, title, message, status, created_at)
                            VALUES ({PH}, 'partner_onboarding_rejected', 'Verification Rejected (24h Timeout)', {PH}, 'unread', {PH})''',
                        (uid, auto_reason, now_iso),
                    )
                except Exception:
                    pass
            conn.commit()
    except Exception as _to_err:
        print(f'[PartnerTimeout] 24h auto-reject check note: {_to_err}')


def finalize_approved_partner_account(user_id):
    """Create partner_profiles & wallet ONLY once Admin approves Partner onboarding."""
    s = _srv()
    try:
        u = s.get_user_by_id(str(user_id))
        if not u:
            return
        s._ensure_role_profile(str(user_id), 'partner', u.get('name'))
        if (u.get('partner_category') or '').lower() == 'store':
            s.get_or_create_wallet(str(user_id), wallet_role='store')
    except Exception as e:
        print(f'[PartnerFinalize] note: {e}')


def cleanup_unapproved_partner_account(user_id):
    """Clean up incomplete/rejected partner draft so no duplicate or fake accounts linger.
    If the user has NO Poster profile / posted tasks, deletes the unapproved user record completely.
    """
    s = _srv()
    PH = s.PH
    uid = str(user_id)
    deleted_user = False
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f"SELECT partner_onboarding_status FROM users WHERE id = {PH}",
            (uid,),
        )
        u_row = cursor.fetchone()
        if not u_row:
            return True
        if (u_row[0] or '').lower() == 'verified':
            return False

        # Clean up store products & store records for unverified stores
        try:
            cursor.execute(
                f"DELETE FROM store_products WHERE store_id IN (SELECT id FROM partner_stores WHERE CAST(owner_partner_id AS VARCHAR) = {PH} AND is_verified = FALSE)",
                (uid,),
            )
            cursor.execute(
                f"DELETE FROM partner_stores WHERE CAST(owner_partner_id AS VARCHAR) = {PH} AND is_verified = FALSE",
                (uid,),
            )
        except Exception:
            pass
        for tbl, col in [
            ('partner_vehicles', 'partner_id'),
            ('vehicle_verification_requests', 'user_id'),
            ('physical_onboarding_requests', 'user_id'),
            ('partner_skill_verifications', 'partner_id'),
        ]:
            try:
                cursor.execute(f"DELETE FROM {tbl} WHERE CAST({col} AS VARCHAR) = {PH}", (uid,))
            except Exception:
                pass

        # Check if user has an independent active Poster profile / posted tasks
        has_poster = False
        try:
            cursor.execute(f"SELECT 1 FROM poster_profiles WHERE CAST(user_id AS VARCHAR) = {PH} LIMIT 1", (uid,))
            if cursor.fetchone():
                has_poster = True
        except Exception:
            pass
        try:
            cursor.execute(f"SELECT 1 FROM tasks WHERE CAST(posted_by AS VARCHAR) = {PH} LIMIT 1", (uid,))
            if cursor.fetchone():
                has_poster = True
        except Exception:
            pass

        if has_poster:
            cursor.execute(
                f'''UPDATE users
                    SET partner_category = NULL,
                        partner_subcategory = NULL,
                        partner_onboarding_status = 'none',
                        partner_onboarding_notes = NULL,
                        partner_onboarding_submitted_at = NULL,
                        physical_verification_status = 'none',
                        physical_verification_rejected_at = NULL,
                        physical_verification_reject_reason = NULL,
                        vehicle_verification_status = 'none',
                        vehicle_verification_rejected_at = NULL,
                        vehicle_verification_reject_reason = NULL,
                        kyc_status = CASE WHEN kyc_status IN ('approved', 'verified') THEN kyc_status ELSE 'none' END,
                        kyc_rejected_at = CASE WHEN kyc_status IN ('approved', 'verified') THEN kyc_rejected_at ELSE NULL END,
                        kyc_flag_reason = CASE WHEN kyc_status IN ('approved', 'verified') THEN kyc_flag_reason ELSE NULL END,
                        session_token = NULL
                    WHERE id = {PH}''',
                (uid,),
            )
            try:
                cursor.execute(f"DELETE FROM partner_profiles WHERE CAST(user_id AS VARCHAR) = {PH}", (uid,))
                cursor.execute(f"DELETE FROM wallets WHERE CAST(user_id AS VARCHAR) = {PH} AND wallet_role IN ('partner', 'store')", (uid,))
            except Exception:
                pass
        else:
            for tbl, col in [
                ('partner_profiles', 'user_id'),
                ('wallets', 'user_id'),
                ('password_resets', 'user_id'),
                ('notifications', 'user_id'),
                ('referrals', 'referred_id'),
            ]:
                try:
                    cursor.execute(f"DELETE FROM {tbl} WHERE CAST({col} AS VARCHAR) = {PH}", (uid,))
                except Exception:
                    pass
            cursor.execute(f"DELETE FROM users WHERE id = {PH}", (uid,))
            deleted_user = True
        conn.commit()
    return deleted_user


def partner_can_accept_category(cursor, partner_id: str, task_category: str, task_title: str = '', task_desc: str = ''):
    """Enforce partner onboarding category, vehicle-based, and per-skill physical verification gating.
    Returns (allowed: bool, message: str, error_code: str | None).
    """
    s = _srv()
    PH = s.PH
    cat = normalize_skill_slug(task_category)

    cursor.execute(
        f'''SELECT kyc_status, physical_verification_status, vehicle_verification_status,
                   partner_category, partner_subcategory, partner_onboarding_status
            FROM users WHERE id = {PH}''',
        (str(partner_id),),
    )
    u_row = cursor.fetchone()
    if not u_row:
        return False, 'Partner user not found', 'USER_NOT_FOUND'
    u = s.dict_from_row(u_row)
    p_cat = normalize_skill_slug(u.get('partner_category') or '')
    p_sub = normalize_skill_slug(u.get('partner_subcategory') or '')
    onb_status = (u.get('partner_onboarding_status') or 'none').lower()

    if p_cat == 'store':
        if p_sub == 'garage' and cat == 'vehicle':
            _ensure_garage_vehicle_types_column(cursor, cursor.connection)
            cursor.execute(
                f"SELECT garage_vehicle_types FROM partner_stores WHERE owner_partner_id = {PH} AND LOWER(category) = 'garage' LIMIT 1",
                (str(partner_id),),
            )
            g_row = cursor.fetchone()
            g_types = set(_parse_garage_vehicle_types(s.dict_from_row(g_row).get('garage_vehicle_types') if g_row else None))
            txt = f"{task_title or ''} {task_desc or ''}".lower()
            vtype = next((c for c in ('scooty', 'bike', 'car') if c in txt), '')
            if vtype and g_types and vtype not in g_types:
                allowed_lbl = ', '.join(t.title() for t in sorted(g_types))
                return False, f'Your garage only accepts {allowed_lbl} tasks.', 'VEHICLE_TYPE_MISMATCH'
            return True, 'OK', None
        return False, 'Store Partners manage store orders and cannot accept delivery or service tasks.', 'STORE_PARTNER_ONLY'

    kyc_status = (u.get('kyc_status') or 'none').lower()
    if kyc_status not in ('approved', 'verified'):
        return False, 'Verification pending or KYC required before accepting tasks.', 'NEEDS_KYC'

    # If partner went through the new onboarding flow and is still pending/rejected
    if p_cat and onb_status in ('pending', 'rejected'):
        return (
            False,
            'Your Partner verification is still under review (takes up to 24 hours). You can explore the app, but cannot accept tasks yet.',
            'ONBOARDING_PENDING',
        )

    # 1. Vehicle-gated categories (delivery / grocery / shopping / moving / driving)
    if cat in VEHICLE_CATEGORIES_SET:
        # Strict isolation: Home/Repair partners (unless specifically grocery home helper) cannot take vehicle tasks
        if p_cat == 'repair':
            return False, f'Your account is registered as a Repair Partner ({p_sub or "repair"}). Only tasks in your selected category can be accepted.', 'CATEGORY_MISMATCH'
        if p_cat == 'home' and not (p_sub == 'grocery' and cat in ('grocery', 'groceries')):
            return False, f'Your account is registered as a Home Service Partner ({p_sub or "home"}). Only tasks in your selected category can be accepted.', 'CATEGORY_MISMATCH'

        cursor.execute(
            f"SELECT vehicle_category FROM partner_vehicles WHERE partner_id = {PH} AND status = 'verified'",
            (str(partner_id),),
        )
        rows = cursor.fetchall()
        unlocked = set()
        for r in rows:
            vc = s.dict_from_row(r).get('vehicle_category', '')
            unlocked.update(VEHICLE_CATEGORY_MAP.get(vc, set()))
        # Also allow Home Partner who specifically verified 'grocery' skill for grocery tasks
        if p_cat == 'home' and p_sub == 'grocery' and cat in ('grocery', 'groceries'):
            phys_status = (u.get('physical_verification_status') or 'none').lower()
            if phys_status == 'verified':
                return True, 'OK', None
        if cat not in unlocked:
            return (
                False,
                f'Verified vehicle required for "{task_category}". Bike/Scooty unlocks Delivery, Grocery & Shopping.',
                'NEEDS_VEHICLE_VERIFICATION',
            )
        return True, 'OK', None

    # 2. Home & Repair per-skill physical verification
    if cat in SKILL_GATED_CATEGORIES:
        if p_cat == 'delivery':
            return False, 'Your account is registered as a Delivery Partner. Only delivery/shopping/grocery tasks for your vehicle can be accepted.', 'CATEGORY_MISMATCH'

        phys_status = (u.get('physical_verification_status') or 'none').lower()
        if phys_status != 'verified':
            return (
                False,
                'Onboarding & physical verification is required before accepting Home & Repair tasks.',
                'NEEDS_PHYSICAL_ONBOARDING',
            )
        cursor.execute(
            f"SELECT skill_slug FROM partner_skill_verifications WHERE partner_id = {PH} AND status = 'verified'",
            (str(partner_id),),
        )
        verified_slugs = {normalize_skill_slug(s.dict_from_row(r).get('skill_slug', '')) for r in cursor.fetchall()}
        if p_sub:
            verified_slugs.add(p_sub)

        # Check specific skill if category is generic ('home' / 'repair') by scanning title/description
        if cat in ('home', 'repair'):
            text = f'{task_title} {task_desc}'.lower()
            matched_specific = [
                slug for slug in verified_slugs
                if slug and (slug.replace('_', ' ') in text or any(a.replace('_', ' ') in text for a in SKILL_ALIASES.get(slug, set())))
            ]
            if matched_specific or _skill_matches_verified(cat, verified_slugs):
                return True, 'OK', None
            return (
                False,
                'You can only accept tasks matching your selected and verified service category.',
                'NEEDS_SKILL_VERIFICATION',
            )

        if not _skill_matches_verified(cat, verified_slugs):
            return (
                False,
                f'You are only allowed to accept tasks for your verified service ({p_sub or "selected service"}), not "{task_category}".',
                'NEEDS_SKILL_VERIFICATION',
            )

    return True, 'OK', None


# ==========================================================
# PARTNER ONBOARDING, VERIFICATION & GATED TASK FEED ROUTES
# ==========================================================

@partner_bp.route('/api/partner/onboarding/select-category', methods=['POST'])
def select_partner_onboarding_category():
    s = _srv()
    return s.require_auth(s.require_app('partner')(_select_partner_onboarding_category))()


def _select_partner_onboarding_category():
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    p_cat = normalize_skill_slug(data.get('partnerCategory') or data.get('category') or '')
    p_sub = normalize_skill_slug(data.get('partnerSubcategory') or data.get('subcategory') or '')
    loc_consent = bool(data.get('locationConsent', False))

    if p_cat not in ('store', 'repair', 'home', 'delivery'):
        return jsonify({'success': False, 'message': 'Invalid partner category. Choose store, repair, home, or delivery.'}), 400

    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'''
            UPDATE users
            SET partner_category = {PH},
                partner_subcategory = {PH},
                location_tracking_consent = CASE WHEN {PH} THEN TRUE ELSE COALESCE(location_tracking_consent, FALSE) END
            WHERE id = {PH}
            ''',
            (p_cat, p_sub or None, loc_consent, str(request.user_id)),
        )
        conn.commit()
    return jsonify({
        'success': True,
        'partnerCategory': p_cat,
        'partnerSubcategory': p_sub,
    })


@partner_bp.route('/api/partner/onboarding/status', methods=['GET'])
def get_partner_onboarding_status():
    s = _srv()
    return s.require_auth(s.require_app('partner')(_get_partner_onboarding_status))()


def _get_partner_onboarding_status():
    s = _srv()
    PH = s.PH
    uid = str(request.user_id)
    enforce_partner_verification_24h_timeout(uid)
    with s.get_db() as (cursor, _):
        cursor.execute(
            f'''SELECT id, name, email, phone, kyc_status, physical_verification_status,
                       vehicle_verification_status, partner_category, partner_subcategory,
                       partner_onboarding_status, partner_onboarding_notes,
                       partner_onboarding_submitted_at,
                       partner_address, partner_pincode, location_tracking_consent
                FROM users WHERE id = {PH}''',
            (uid,),
        )
        u = s.dict_from_row(cursor.fetchone())
        cursor.execute(
            f'SELECT * FROM partner_stores WHERE owner_partner_id = {PH} ORDER BY created_at DESC LIMIT 1',
            (uid,),
        )
        st_row = cursor.fetchone()
        store = s.dict_from_row(st_row) if st_row else None
        cursor.execute(
            f'SELECT id, vehicle_type, vehicle_category, dl_number, rc_number, status, reject_reason, created_at FROM partner_vehicles WHERE partner_id = {PH} ORDER BY created_at DESC',
            (uid,),
        )
        vehicles = [s.dict_from_row(r) for r in cursor.fetchall()]
        cursor.execute(
            f'SELECT id, category_slug, skill_slug, skill_label, status, reject_reason, created_at FROM partner_skill_verifications WHERE partner_id = {PH} ORDER BY created_at DESC',
            (uid,),
        )
        skills = [s.dict_from_row(r) for r in cursor.fetchall()]

    return jsonify({
        'success': True,
        'partnerCategory': u.get('partner_category'),
        'partnerSubcategory': u.get('partner_subcategory'),
        'onboardingStatus': u.get('partner_onboarding_status') or 'none',
        'onboardingNotes': u.get('partner_onboarding_notes'),
        'onboardingSubmittedAt': u.get('partner_onboarding_submitted_at'),
        'kycStatus': u.get('kyc_status') or 'none',
        'vehicleVerificationStatus': u.get('vehicle_verification_status') or 'none',
        'physicalVerificationStatus': u.get('physical_verification_status') or 'none',
        'locationTrackingConsent': bool(u.get('location_tracking_consent', False)),
        'store': store,
        'vehicles': vehicles,
        'skills': skills,
    })


@partner_bp.route('/api/partner/onboarding/resubmit-reset', methods=['POST'])
def resubmit_reset_partner_onboarding():
    s = _srv()
    return s.require_auth(_resubmit_reset_partner_onboarding)()


def _resubmit_reset_partner_onboarding():
    deleted_user = cleanup_unapproved_partner_account(request.user_id)
    return jsonify({
        'success': True,
        'accountDeleted': deleted_user,
        'message': 'Previous unapproved verification cleared. Please log in or register again.',
    })


@partner_bp.route('/api/partner/onboarding/home-repair', methods=['POST'])
def submit_home_repair_onboarding():
    s = _srv()
    return s.require_auth(s.require_app('partner')(_submit_home_repair_onboarding))()


def _submit_home_repair_onboarding():
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    uid = str(request.user_id)

    p_cat = normalize_skill_slug(data.get('partnerCategory') or data.get('category') or 'home')
    service_type = (data.get('serviceType') or data.get('service') or '').strip()
    service_slug = normalize_skill_slug(service_type)
    name = (data.get('name') or '').strip()
    phone = (data.get('phone') or data.get('primaryPhone') or '').strip()
    alt_phone = (data.get('alternativePhone') or '').strip()
    email = (data.get('email') or '').strip()
    address = (data.get('address') or '').strip()
    pincode = (data.get('pincode') or '').strip()
    govt_id_type = (data.get('govtIdType') or 'Aadhaar Card').strip()
    govt_id_number = (data.get('govtIdNumber') or '').strip().upper()
    doc_front = data.get('docFrontImage')
    doc_back = data.get('docBackImage')
    live_photo = data.get('livePhoto')
    notes = (data.get('notes') or '').strip()

    if not name or not phone or not address or not service_type or not govt_id_number:
        return jsonify({'success': False, 'message': 'Name, mobile number, address, service type, and identity document number are required.'}), 400

    fmt_ok, govt_id_number, fmt_err = s._validate_gov_id_format(govt_id_type, govt_id_number)
    if not fmt_ok:
        return jsonify({'success': False, 'message': fmt_err}), 400

    if alt_phone and alt_phone == phone:
        return jsonify({'success': False, 'message': 'Alternative mobile number must be different from primary mobile number.'}), 400

    scan_res = {'ocrStatus': 'no_image', 'detectedType': None, 'detectedNumber': None, 'note': ''}
    if doc_front:
        scan_res = s._scan_and_verify_document_image(doc_front, govt_id_type, govt_id_number)
        if not scan_res['ok']:
            return jsonify({'success': False, 'message': scan_res['note'], 'ocrStatus': scan_res['ocrStatus']}), 400

    full_address = f'{address}, PIN {pincode}' if pincode and pincode not in address else address
    now_dt = datetime.datetime.now(datetime.timezone.utc)
    now = now_dt.isoformat()

    with s.get_db() as (cursor, conn):
        cursor.execute(
            f"""SELECT id FROM physical_onboarding_requests
                WHERE CAST(user_id AS VARCHAR) = {PH}
                  AND LOWER(COALESCE(partner_category, '')) = LOWER({PH})
                  AND LOWER(COALESCE(skills, '')) = LOWER({PH})
                  AND LOWER(COALESCE(status, 'pending')) = 'pending'
                ORDER BY id DESC LIMIT 1""",
            (uid, p_cat, service_type),
        )
        existing_por = cursor.fetchone()
        if existing_por:
            req_id = s.dict_from_row(existing_por)['id']
            cursor.execute(
                f'''
                UPDATE physical_onboarding_requests
                SET user_name = {PH}, address = {PH}, primary_phone = {PH}, alternative_phone = {PH},
                    govt_id_type = {PH}, govt_id_number = {PH}, notes = {PH},
                    live_photo = {PH}, email = {PH}, pincode = {PH},
                    doc_front_image = {PH}, doc_back_image = {PH},
                    ocr_status = {PH}, ocr_detected_type = {PH}, ocr_detected_number = {PH}, ocr_flag_reason = {PH},
                    created_at = {PH}
                WHERE id = {PH}
                ''',
                (name, full_address, phone, (alt_phone or None),
                 govt_id_type, govt_id_number, notes, live_photo, email, pincode, doc_front, doc_back,
                 scan_res.get('ocrStatus'), scan_res.get('detectedType'), scan_res.get('detectedNumber'), scan_res.get('note'),
                 now_dt, req_id),
            )
        else:
            cursor.execute(
                f'''
                INSERT INTO physical_onboarding_requests
                    (user_id, user_name, address, primary_phone, alternative_phone, skills,
                     govt_id_type, govt_id_number, preferred_slot, notes, status,
                     live_photo, email, pincode, doc_front_image, doc_back_image, partner_category,
                     ocr_status, ocr_detected_type, ocr_detected_number, ocr_flag_reason, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'Flexible / In-person', {PH}, 'pending',
                        {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                        {PH}, {PH}, {PH}, {PH}, {PH})
                RETURNING id
                ''',
                (uid, name, full_address, phone, (alt_phone or None), service_type,
                 govt_id_type, govt_id_number, notes, live_photo, email, pincode, doc_front, doc_back, p_cat,
                 scan_res.get('ocrStatus'), scan_res.get('detectedType'), scan_res.get('detectedNumber'), scan_res.get('note'), now_dt),
            )
            req_id = s.dict_from_row(cursor.fetchone())['id']

        # Upsert per-skill verification request
        cursor.execute(
            f'SELECT id FROM partner_skill_verifications WHERE partner_id = {PH} AND skill_slug = {PH}',
            (uid, service_slug),
        )
        if cursor.fetchone():
            cursor.execute(
                f'''UPDATE partner_skill_verifications
                    SET status = 'pending', reject_reason = NULL, category_slug = {PH}, skill_label = {PH}, notes = {PH}, updated_at = {PH}
                    WHERE partner_id = {PH} AND skill_slug = {PH}''',
                (p_cat, service_type, notes, now, uid, service_slug),
            )
        else:
            cursor.execute(
                f'''INSERT INTO partner_skill_verifications
                    (partner_id, category_slug, skill_slug, skill_label, status, notes, created_at, updated_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, 'pending', {PH}, {PH}, {PH})''',
                (uid, p_cat, service_slug, service_type, notes, now, now),
            )

        # Also update user profile + KYC doc snapshot if not already verified
        doc_type_norm = 'aadhaar' if 'aadhaar' in govt_id_type.lower() else ('pan' if 'pan' in govt_id_type.lower() else 'voter_id')
        cursor.execute(
            f'''UPDATE users
                SET name = COALESCE(NULLIF({PH}, ''), name),
                    phone = COALESCE(NULLIF({PH}, ''), phone),
                    partner_category = {PH},
                    partner_subcategory = {PH},
                    partner_onboarding_status = 'pending',
                    partner_onboarding_submitted_at = {PH},
                    partner_onboarding_notes = NULL,
                    partner_address = {PH},
                    partner_pincode = {PH},
                    partner_live_photo = COALESCE({PH}, partner_live_photo),
                    physical_verification_status = 'pending',
                    kyc_document_type = COALESCE(NULLIF(kyc_document_type, ''), {PH}),
                    kyc_document_number = COALESCE(NULLIF(kyc_document_number, ''), {PH}),
                    kyc_document_image = COALESCE({PH}, kyc_document_image),
                    kyc_document_image_back = COALESCE({PH}, kyc_document_image_back),
                    kyc_live_selfie = COALESCE({PH}, kyc_live_selfie),
                    kyc_status = CASE WHEN kyc_status IN ('approved', 'verified') THEN kyc_status ELSE 'pending' END
                WHERE id = {PH}''',
            (name, phone, p_cat, service_slug, now, full_address, pincode, live_photo,
             doc_type_norm, govt_id_number, doc_front, doc_back, live_photo, uid),
        )
        conn.commit()

    return jsonify({
        'success': True,
        'requestId': req_id,
        'status': 'pending',
        'message': 'Request submitted! Verification takes up to 24 hours.',
    }), 201


@partner_bp.route('/api/partner/vehicle-verification/request', methods=['POST'])
@partner_bp.route('/api/helper/vehicle-verification/request', methods=['POST'])
def submit_partner_vehicle_verification():
    s = _srv()
    return s.require_auth(_submit_partner_vehicle_verification)()


def _submit_partner_vehicle_verification():
    s = _srv()
    PH = s.PH
    if request.content_type and 'multipart/form-data' in request.content_type:
        data = request.form.to_dict()
        # Handle uploaded files if sent as multipart
        import base64
        def _file_to_data_uri(key):
            f = request.files.get(key)
            if not f:
                return None
            raw = f.read()
            if not raw:
                return None
            mime = f.mimetype or 'image/jpeg'
            return f'data:{mime};base64,' + base64.b64encode(raw).decode('ascii')
        dl_image = _file_to_data_uri('dlImage') or data.get('dlImage')
        rc_image = _file_to_data_uri('rcImage') or data.get('rcImage')
        insurance_image = _file_to_data_uri('insuranceImage') or data.get('insuranceImage')
        puc_image = _file_to_data_uri('pucImage') or data.get('pucImage')
        permit_image = _file_to_data_uri('permitImage') or data.get('permitImage')
        fitness_image = _file_to_data_uri('fitnessImage') or data.get('fitnessImage')
        live_photo = _file_to_data_uri('livePhoto') or data.get('livePhoto')
    else:
        data = request.get_json(silent=True) or {}
        dl_image = data.get('dlImage') or data.get('dl_image')
        rc_image = data.get('rcImage') or data.get('rc_image')
        insurance_image = data.get('insuranceImage')
        puc_image = data.get('pucImage')
        permit_image = data.get('permitImage')
        fitness_image = data.get('fitnessImage')
        live_photo = data.get('livePhoto')

    vehicle_type = (data.get('vehicleType') or data.get('vehicle_type') or 'Two Wheeler (Bike / Scooter)').strip()
    dl_number = (data.get('dlNumber') or data.get('dl_number') or '').strip().upper()
    rc_number = (data.get('rcNumber') or data.get('rc_number') or '').strip().upper()
    vehicle_reg = (data.get('vehicleRegNumber') or rc_number).strip().upper()
    dl_expiry = (data.get('dlExpiry') or '').strip()
    rc_expiry = (data.get('rcExpiry') or '').strip()
    insurance_number = (data.get('insuranceNumber') or '').strip().upper()
    insurance_expiry = (data.get('insuranceExpiry') or '').strip()
    puc_number = (data.get('pucNumber') or '').strip().upper()
    puc_expiry = (data.get('pucExpiry') or '').strip()
    permit_number = (data.get('permitNumber') or '').strip().upper()
    fitness_number = (data.get('fitnessNumber') or '').strip().upper()
    full_name = (data.get('name') or data.get('fullName') or '').strip()
    phone = (data.get('phone') or data.get('primaryPhone') or '').strip()
    email = (data.get('email') or '').strip()
    address = (data.get('address') or '').strip()
    loc_consent = str(data.get('locationConsent', 'true')).lower() in ('true', '1', 'yes')
    notes = (data.get('notes') or '').strip()

    if not dl_number or not rc_number:
        return jsonify({'success': False, 'message': 'Driving License number and Vehicle RC number are required.'}), 400

    v_cat = normalize_vehicle_category(vehicle_type)
    now = _now_iso()
    uid = str(request.user_id)
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f"""SELECT id FROM partner_vehicles
                WHERE CAST(partner_id AS VARCHAR) = {PH}
                  AND LOWER(COALESCE(vehicle_type, '')) = LOWER({PH})
                  AND LOWER(COALESCE(status, 'pending')) = 'pending'
                ORDER BY id DESC LIMIT 1""",
            (uid, vehicle_type),
        )
        existing_pv = cursor.fetchone()
        if existing_pv:
            req_id = s.dict_from_row(existing_pv)['id']
            cursor.execute(
                f'''
                UPDATE partner_vehicles
                SET vehicle_category = {PH}, dl_number = {PH}, rc_number = {PH}, dl_image = {PH}, rc_image = {PH},
                    full_name = {PH}, phone = {PH}, email = {PH}, address = {PH}, live_photo = {PH},
                    vehicle_reg_number = {PH}, dl_expiry = {PH}, rc_expiry = {PH},
                    insurance_number = {PH}, insurance_expiry = {PH}, insurance_image = {PH},
                    puc_number = {PH}, puc_expiry = {PH}, puc_image = {PH},
                    permit_number = {PH}, permit_image = {PH}, fitness_number = {PH}, fitness_image = {PH},
                    location_consent = {PH}, notes = {PH}, updated_at = {PH}
                WHERE id = {PH}
                ''',
                (v_cat, dl_number, rc_number, dl_image, rc_image,
                 full_name, phone, email, address, live_photo, vehicle_reg, dl_expiry, rc_expiry,
                 insurance_number, insurance_expiry, insurance_image, puc_number, puc_expiry, puc_image,
                 permit_number, permit_image, fitness_number, fitness_image, loc_consent,
                 notes, now, req_id),
            )
        else:
            cursor.execute(
                f'''
                INSERT INTO partner_vehicles
                    (partner_id, vehicle_type, vehicle_category, dl_number, rc_number, dl_image, rc_image,
                     full_name, phone, email, address, live_photo, vehicle_reg_number, dl_expiry, rc_expiry,
                     insurance_number, insurance_expiry, insurance_image, puc_number, puc_expiry, puc_image,
                     permit_number, permit_image, fitness_number, fitness_image, location_consent,
                     notes, status, created_at, updated_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                        {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                        {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                        {PH}, {PH}, {PH}, {PH}, {PH},
                        {PH}, 'pending', {PH}, {PH})
                RETURNING id
                ''',
                (uid, vehicle_type, v_cat, dl_number, rc_number, dl_image, rc_image,
                 full_name, phone, email, address, live_photo, vehicle_reg, dl_expiry, rc_expiry,
                 insurance_number, insurance_expiry, insurance_image, puc_number, puc_expiry, puc_image,
                 permit_number, permit_image, fitness_number, fitness_image, loc_consent,
                 notes, now, now),
            )
            req_id = s.dict_from_row(cursor.fetchone())['id']

        # Also mirror into vehicle_verification_requests for WorkmateAdmin compatibility (upsert pending)
        try:
            cursor.execute(
                f"""SELECT id FROM vehicle_verification_requests
                    WHERE CAST(user_id AS VARCHAR) = {PH}
                      AND LOWER(COALESCE(vehicle_type, '')) = LOWER({PH})
                      AND LOWER(COALESCE(status, 'pending')) = 'pending'
                    ORDER BY id DESC LIMIT 1""",
                (uid, vehicle_type),
            )
            existing_vr = cursor.fetchone()
            vr_notes = f'Ins:{insurance_number} PUC:{puc_number} {notes}'.strip()
            if existing_vr:
                vr_id = s.dict_from_row(existing_vr)['id']
                cursor.execute(
                    f'''UPDATE vehicle_verification_requests
                        SET user_name = {PH}, address = {PH}, primary_phone = {PH},
                            dl_number = {PH}, rc_number = {PH}, dl_image = {PH}, rc_image = {PH},
                            notes = {PH}, updated_at = NOW()
                        WHERE id = {PH}''',
                    (full_name or 'Partner', address or 'India', phone or '',
                     dl_number, rc_number, dl_image, rc_image, vr_notes, vr_id),
                )
            else:
                cursor.execute(
                    f'''
                    INSERT INTO vehicle_verification_requests
                        (user_id, user_name, address, primary_phone, vehicle_type, dl_number, rc_number,
                         dl_image, rc_image, notes, status, created_at, updated_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'pending', NOW(), NOW())
                    ''',
                    (uid, full_name or 'Partner', address or 'India', phone or '', vehicle_type, dl_number, rc_number,
                     dl_image, rc_image, vr_notes),
                )
        except Exception:
            pass

        cursor.execute(
            f'''UPDATE users
                SET vehicle_verification_status = 'pending',
                    partner_category = 'delivery',
                    partner_subcategory = {PH},
                    partner_onboarding_status = 'pending',
                    partner_onboarding_submitted_at = {PH},
                    partner_onboarding_notes = NULL,
                    location_tracking_consent = CASE WHEN {PH} THEN TRUE ELSE COALESCE(location_tracking_consent, FALSE) END,
                    partner_address = COALESCE(NULLIF({PH}, ''), partner_address),
                    partner_live_photo = COALESCE({PH}, partner_live_photo)
                WHERE id = {PH}''',
            (v_cat, now, loc_consent, address, live_photo, uid),
        )
        conn.commit()

    unlocked = sorted(VEHICLE_CATEGORY_MAP.get(v_cat, set()))
    return jsonify({
        'success': True,
        'requestId': req_id,
        'vehicleCategory': v_cat,
        'status': 'pending',
        'unlocksCategories': unlocked,
        'message': 'Vehicle registration & KYC submitted! Verification takes up to 24 hours.',
    }), 201


@partner_bp.route('/api/partner/vehicle-verification/status', methods=['GET'])
def get_partner_vehicle_status():
    s = _srv()
    return s.require_auth(s.require_app('partner')(_get_partner_vehicle_status))()


def _get_partner_vehicle_status():
    s = _srv()
    PH = s.PH
    with s.get_db() as (cursor, _):
        cursor.execute(
            f'''
            SELECT id, vehicle_type, vehicle_category, dl_number, rc_number, status, reject_reason, verified_at, created_at
            FROM partner_vehicles
            WHERE partner_id = {PH}
            ORDER BY created_at DESC
            ''',
            (str(request.user_id),),
        )
        vehicles = [s.dict_from_row(r) for r in cursor.fetchall()]

    unlocked = set()
    for v in vehicles:
        if v.get('status') == 'verified':
            unlocked.update(VEHICLE_CATEGORY_MAP.get(v.get('vehicle_category', ''), set()))
    return jsonify({
        'success': True,
        'vehicles': vehicles,
        'unlockedCategories': sorted(unlocked),
    })


@partner_bp.route('/api/admin/vehicle-verification/<int:req_id>/verify', methods=['POST'])
def admin_verify_vehicle(req_id):
    s = _srv()
    return s.require_admin(_admin_verify_vehicle)(req_id)


def _admin_verify_vehicle(req_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    action = (data.get('action') or '').strip().lower()
    reason = (data.get('reason') or '').strip()
    if action not in ('approve', 'reject'):
        return jsonify({'success': False, 'message': 'action must be approve or reject'}), 400

    now = _now_iso()
    new_status = 'verified' if action == 'approve' else 'rejected'
    with s.get_db() as (cursor, conn):
        cursor.execute(f'SELECT partner_id, vehicle_category FROM partner_vehicles WHERE id = {PH}', (req_id,))
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Vehicle request not found'}), 404
        rec = s.dict_from_row(row)
        partner_id = rec['partner_id']

        cursor.execute(
            f'''
            UPDATE partner_vehicles
            SET status = {PH}, reject_reason = {PH}, verified_by = {PH},
                verified_at = {PH}, rejected_at = {PH}, updated_at = {PH}
            WHERE id = {PH}
            ''',
            (
                new_status,
                reason if new_status == 'rejected' else None,
                str(request.user_id),
                now if new_status == 'verified' else None,
                now if new_status == 'rejected' else None,
                now,
                req_id,
            ),
        )
        cursor.execute(
            f'UPDATE users SET vehicle_verification_status = {PH}, partner_onboarding_status = {PH}, partner_onboarding_notes = {PH} WHERE id = {PH}',
            (new_status, new_status, None if new_status == 'verified' else reason, partner_id),
        )
        conn.commit()
    if new_status == 'verified':
        finalize_approved_partner_account(partner_id)

    s.send_fcm_to_user(
        partner_id,
        'Vehicle Verification Update',
        'Your vehicle verification is approved! Delivery categories are now unlocked.'
        if new_status == 'verified'
        else f'Vehicle verification rejected: {reason or "Check documents"}',
        data={'type': 'vehicle_verification', 'status': new_status},
        app_type='partner',
    )
    return jsonify({'success': True, 'status': new_status})


@partner_bp.route('/api/partner/skills', methods=['GET'])
def list_partner_skills():
    s = _srv()
    return s.require_auth(s.require_app('partner')(_list_partner_skills))()


def _list_partner_skills():
    s = _srv()
    PH = s.PH
    with s.get_db() as (cursor, _):
        cursor.execute(
            f'''
            SELECT id, category_slug, skill_slug, skill_label, status, reject_reason, verified_at, created_at
            FROM partner_skill_verifications
            WHERE partner_id = {PH}
            ORDER BY created_at DESC
            ''',
            (str(request.user_id),),
        )
        rows = [s.dict_from_row(r) for r in cursor.fetchall()]
    return jsonify({'success': True, 'skills': rows})


@partner_bp.route('/api/partner/skills/request', methods=['POST'])
def request_partner_skill_verification():
    s = _srv()
    return s.require_auth(s.require_app('partner')(_request_partner_skill_verification))()


def _request_partner_skill_verification():
    """Add or request physical verification for a specific skill (each skill verified individually)."""
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    skills_input = data.get('skills')
    if not skills_input and data.get('skill'):
        skills_input = [{'skill': data.get('skill'), 'category': data.get('category', 'repair')}]
    if not isinstance(skills_input, list) or not skills_input:
        return jsonify({'success': False, 'message': 'Provide at least one skill to verify.'}), 400

    now = _now_iso()
    created_or_updated = []
    with s.get_db() as (cursor, conn):
        for item in skills_input:
            if isinstance(item, str):
                label = item.strip()
                cat_slug = 'repair'
            else:
                label = (item.get('skill') or item.get('label') or '').strip()
                cat_slug = normalize_skill_slug(item.get('category') or 'repair')
            if not label:
                continue
            slug = normalize_skill_slug(label)
            cursor.execute(
                f'SELECT id, status FROM partner_skill_verifications WHERE partner_id = {PH} AND skill_slug = {PH}',
                (str(request.user_id), slug),
            )
            existing = cursor.fetchone()
            if existing and s.dict_from_row(existing).get('status') == 'verified':
                created_or_updated.append({'skillSlug': slug, 'status': 'verified'})
                continue
            if existing:
                cursor.execute(
                    f'''
                    UPDATE partner_skill_verifications
                    SET status = 'pending', reject_reason = NULL, updated_at = {PH}
                    WHERE partner_id = {PH} AND skill_slug = {PH}
                    ''',
                    (now, str(request.user_id), slug),
                )
            else:
                cursor.execute(
                    f'''
                    INSERT INTO partner_skill_verifications
                        (partner_id, category_slug, skill_slug, skill_label, status, notes, created_at, updated_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, 'pending', {PH}, {PH}, {PH})
                    ''',
                    (str(request.user_id), cat_slug, slug, label, data.get('notes'), now, now),
                )
            created_or_updated.append({'skillSlug': slug, 'skillLabel': label, 'status': 'pending'})
        conn.commit()

    return jsonify({
        'success': True,
        'message': 'Physical skill verification requested. Existing verified skills remain active.',
        'skills': created_or_updated,
    }), 201


@partner_bp.route('/api/admin/partner-skills/<int:skill_req_id>/verify', methods=['POST'])
def admin_verify_partner_skill(skill_req_id):
    s = _srv()
    return s.require_admin(_admin_verify_partner_skill)(skill_req_id)


def _admin_verify_partner_skill(skill_req_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    action = (data.get('action') or '').strip().lower()
    reason = (data.get('reason') or '').strip()
    if action not in ('approve', 'reject'):
        return jsonify({'success': False, 'message': 'action must be approve or reject'}), 400
    new_status = 'verified' if action == 'approve' else 'rejected'
    now = _now_iso()
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'SELECT partner_id, skill_label FROM partner_skill_verifications WHERE id = {PH}',
            (skill_req_id,),
        )
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Skill request not found'}), 404
        rec = s.dict_from_row(row)
        cursor.execute(
            f'''
            UPDATE partner_skill_verifications
            SET status = {PH}, reject_reason = {PH}, verified_by = {PH},
                verified_at = {PH}, updated_at = {PH}
            WHERE id = {PH}
            ''',
            (new_status, reason if new_status == 'rejected' else None, str(request.user_id),
             now if new_status == 'verified' else None, now, skill_req_id),
        )
        if new_status == 'verified':
            cursor.execute(
                f"UPDATE users SET physical_verification_status = 'verified', partner_onboarding_status = 'verified' WHERE id = {PH}",
                (rec['partner_id'],),
            )
        elif new_status == 'rejected':
            cursor.execute(
                f"UPDATE users SET partner_onboarding_status = 'rejected' WHERE id = {PH} AND partner_onboarding_status = 'pending'",
                (rec['partner_id'],),
            )
        conn.commit()
    if new_status == 'verified':
        finalize_approved_partner_account(rec['partner_id'])

    s.send_fcm_to_user(
        rec['partner_id'],
        'Skill Verification Update',
        f'Your skill "{rec["skill_label"]}" is now physically verified!'
        if new_status == 'verified'
        else f'Skill "{rec["skill_label"]}" rejected: {reason or "Contact support"}',
        data={'type': 'skill_verification', 'status': new_status},
        app_type='partner',
    )
    return jsonify({'success': True, 'status': new_status})


@partner_bp.route('/api/partner/tasks', methods=['GET'])
def get_partner_eligible_tasks():
    """Return active tasks strictly eligible for this Partner's verified vehicle & skills."""
    s = _srv()
    return s.require_auth(s.require_app('partner')(_get_partner_eligible_tasks))()


def _get_partner_eligible_tasks():
    s = _srv()
    PH = s.PH
    process_expired_store_offers()
    now = _now_iso()
    lat = request.args.get('lat', type=float)
    lng = request.args.get('lng', type=float)
    radius_km = request.args.get('radius', 15.0, type=float)

    eligible_tasks = []
    with s.get_db() as (cursor, _):
        cursor.execute(
            f'''
            SELECT t.*, u.name AS poster_name, u.rating AS poster_rating,
                   ps.store_name, ps.address AS store_address, ps.lat AS store_lat, ps.lng AS store_lng,
                   so.id AS store_order_id, so.items_json, so.items_total, so.status AS store_order_status
            FROM tasks t
            LEFT JOIN users u ON u.id = t.posted_by
            LEFT JOIN partner_stores ps ON ps.id = t.store_id
            LEFT JOIN store_orders so ON so.task_id = t.id
            WHERE t.status = 'active'
              AND (t.expires_at IS NULL OR t.expires_at > {PH})
              AND t.posted_by != {PH}
            ORDER BY t.posted_at DESC
            LIMIT 100
            ''',
            (now, str(request.user_id)),
        )
        rows = [s.dict_from_row(r) for r in cursor.fetchall()]

        for task in rows:
            # Store delivery orders are only visible to delivery partners AFTER store accepts
            if task.get('order_type') == 'store_delivery' and task.get('store_order_status') != 'accepted_packing':
                continue
            ok, _, _ = partner_can_accept_category(
                cursor,
                str(request.user_id),
                task.get('category') or 'other',
                task.get('title') or '',
                task.get('description') or '',
            )
            if not ok:
                continue
            if lat is not None and lng is not None and task.get('location_lat') and task.get('location_lng'):
                dist = haversine_km(lat, lng, float(task['location_lat']), float(task['location_lng']))
                if dist > radius_km:
                    continue
                task['distanceKm'] = round(dist, 2)
            eligible_tasks.append(task)

    return jsonify({'success': True, 'tasks': eligible_tasks})


# ==========================================================
# STORE PARTNER ONBOARDING, CATALOG & 5 KM DISCOVERY
# ==========================================================

@partner_bp.route('/api/partner/stores', methods=['POST'])
def create_or_update_store():
    s = _srv()
    return s.require_auth(s.require_app('partner')(_create_or_update_store))()


def _create_or_update_store():
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    owner_name = (data.get('ownerName') or data.get('owner_name') or '').strip()
    store_name = (data.get('storeName') or data.get('store_name') or '').strip()
    category = normalize_skill_slug(data.get('category') or 'grocery')
    address = (data.get('address') or '').strip()
    pincode = (data.get('pincode') or '').strip()
    lat = data.get('lat')
    lng = data.get('lng')
    open_time = (data.get('openTime') or '08:00').strip()
    close_time = (data.get('closeTime') or '22:00').strip()
    kyc_doc_url = data.get('kycDocUrl') or data.get('kyc_doc_url')
    gst_enabled = bool(data.get('gstEnabled', False))
    gst_number = (data.get('gstNumber') or '').strip().upper() if gst_enabled else None
    gst_rate = float(data.get('gstRate') or (5.0 if gst_enabled else 0.0))
    store_owner_photo = data.get('storeOwnerPhoto') or data.get('store_owner_photo')
    products = data.get('products') or []
    raw_vehicle_types = data.get('garageVehicleTypes') or data.get('garage_vehicle_types')
    garage_vehicle_types = _parse_garage_vehicle_types(raw_vehicle_types) if category == 'garage' else []

    if not store_name or not address or lat is None or lng is None:
        return jsonify({'success': False, 'message': 'storeName, address, lat, and lng are required.'}), 400
    if gst_enabled and (not gst_number or len(gst_number) < 15):
        return jsonify({'success': False, 'message': 'Valid 15-character GSTIN is required when GST is enabled.'}), 400

    full_address = f'{address}, PIN {pincode}' if pincode and pincode not in address else address
    now = _now_iso()
    uid = str(request.user_id)
    with s.get_db() as (cursor, conn):
        _ensure_garage_vehicle_types_column(cursor, conn)
        cursor.execute(
            f"""SELECT id FROM partner_stores
                WHERE CAST(owner_partner_id AS VARCHAR) = {PH}
                  AND LOWER(COALESCE(category, '')) = LOWER({PH})
                ORDER BY is_verified DESC, id DESC LIMIT 1""",
            (uid, category),
        )
        existing_store = cursor.fetchone()
        if existing_store:
            store_id = s.dict_from_row(existing_store)['id']
            cursor.execute(
                f'''
                UPDATE partner_stores
                SET owner_name = COALESCE({PH}, owner_name),
                    store_name = {PH},
                    address = {PH},
                    pincode = COALESCE({PH}, pincode),
                    lat = {PH},
                    lng = {PH},
                    open_time = {PH},
                    close_time = {PH},
                    kyc_doc_url = COALESCE({PH}, kyc_doc_url),
                    gst_enabled = {PH},
                    gst_number = {PH},
                    gst_rate = {PH},
                    store_owner_photo = COALESCE({PH}, store_owner_photo),
                    garage_vehicle_types = COALESCE({PH}, garage_vehicle_types),
                    reject_reason = NULL,
                    is_open = TRUE,
                    updated_at = {PH}
                WHERE id = {PH}
                RETURNING *
                ''',
                (owner_name or None, store_name, full_address, pincode or None,
                 float(lat), float(lng), open_time, close_time, kyc_doc_url,
                 gst_enabled, gst_number, gst_rate, store_owner_photo,
                 json.dumps(garage_vehicle_types) if category == 'garage' else None, now, store_id),
            )
            store = s.dict_from_row(cursor.fetchone())
            if products:
                cursor.execute(f'DELETE FROM store_products WHERE store_id = {PH}', (store_id,))
        else:
            cursor.execute(
                f'''
                INSERT INTO partner_stores
                    (owner_partner_id, owner_name, store_name, category, address, pincode, lat, lng,
                     open_time, close_time, kyc_doc_url, gst_enabled, gst_number, gst_rate,
                     store_owner_photo, garage_vehicle_types, is_verified, is_open, created_at, updated_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                        {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                        {PH}, {PH}, FALSE, TRUE, {PH}, {PH})
                RETURNING *
                ''',
                (uid, owner_name or None, store_name, category, full_address, pincode or None,
                 float(lat), float(lng), open_time, close_time, kyc_doc_url,
                 gst_enabled, gst_number, gst_rate, store_owner_photo,
                 json.dumps(garage_vehicle_types) if category == 'garage' else None, now, now),
            )
            store = s.dict_from_row(cursor.fetchone())
            store_id = store['id']

        if store.get('category') == 'garage':
            store['garageVehicleTypes'] = _parse_garage_vehicle_types(store.get('garage_vehicle_types'))

        product_rows = []
        for p in products:
            p_name = (p.get('name') or '').strip()
            p_unit = (p.get('unit') or '1 pc').strip()
            p_price = float(p.get('price') or 0)
            p_master_id = p.get('masterProductId')
            if not p_name or p_price <= 0:
                continue
            product_rows.append((store_id, p_master_id, p_name, category, p_unit, p_price, now, now))
        if product_rows:
            cursor.executemany(
                f'''INSERT INTO store_products
                    (store_id, master_product_id, name, category, unit, price, in_stock, created_at, updated_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, TRUE, {PH}, {PH})''',
                product_rows,
            )
        saved_count = len(product_rows)

        cursor.execute(
            f'''UPDATE users
                SET partner_category = 'store',
                    partner_subcategory = {PH},
                    partner_onboarding_status = 'pending',
                    partner_onboarding_submitted_at = {PH},
                    partner_onboarding_notes = NULL,
                    partner_address = COALESCE(NULLIF({PH}, ''), partner_address),
                    partner_pincode = COALESCE(NULLIF({PH}, ''), partner_pincode),
                    partner_live_photo = COALESCE({PH}, partner_live_photo)
                WHERE id = {PH}''',
            (category, now, full_address, pincode, store_owner_photo, uid),
        )
        conn.commit()
    return jsonify({'success': True, 'store': store, 'productsCount': saved_count}), 201


@partner_bp.route('/api/admin/stores/<int:store_id>/verify', methods=['POST'])
def admin_verify_store(store_id):
    s = _srv()
    return s.require_admin(_admin_verify_store)(store_id)


def _admin_verify_store(store_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    approved = bool(data.get('approved', True))
    reason = (data.get('reason') or '').strip()
    now = _now_iso()
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'UPDATE partner_stores SET is_verified = {PH}, reject_reason = {PH}, updated_at = {PH} WHERE id = {PH} RETURNING *',
            (approved, None if approved else (reason or 'Verification rejected'), now, store_id),
        )
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Store not found'}), 404
        store = s.dict_from_row(row)
        owner_id = str(store['owner_partner_id'])
        new_onb = 'verified' if approved else 'rejected'
        cursor.execute(
            f"UPDATE users SET partner_onboarding_status = {PH}, partner_onboarding_notes = {PH} WHERE id = {PH}",
            (new_onb, None if approved else reason, owner_id),
        )
        conn.commit()
    if approved:
        finalize_approved_partner_account(owner_id)

    s.send_fcm_to_user(
        owner_id,
        'Store Verification Approved! 🏪' if approved else 'Store Verification Rejected',
        f'Your store "{store["store_name"]}" is now live! Customers within {MAX_STORE_RADIUS_KM:.0f} km can order.'
        if approved
        else f'Your store "{store["store_name"]}" was rejected: {reason or "Check business proof & KYC."}',
        data={'type': 'store_verification', 'storeId': str(store_id), 'status': new_onb},
        app_type='partner',
    )
    return jsonify({'success': True, 'store': store})


@partner_bp.route('/api/partner/stores/mine', methods=['GET'])
def get_my_stores():
    s = _srv()
    return s.require_auth(s.require_app('partner')(_get_my_stores))()


def _get_my_stores():
    s = _srv()
    PH = s.PH
    with s.get_db() as (cursor, conn):
        _ensure_garage_vehicle_types_column(cursor, conn)
        cursor.execute(
            f'SELECT * FROM partner_stores WHERE owner_partner_id = {PH} ORDER BY created_at DESC',
            (str(request.user_id),),
        )
        stores = [s.dict_from_row(r) for r in cursor.fetchall()]
        for st in stores:
            if (st.get('category') or '').lower() == 'garage':
                st['garageVehicleTypes'] = _parse_garage_vehicle_types(st.get('garage_vehicle_types'))
    return jsonify({'success': True, 'stores': stores})


@partner_bp.route('/api/partner/stores/<int:store_id>/toggle-open', methods=['PATCH'])
def toggle_store_open(store_id):
    s = _srv()
    return s.require_auth(s.require_app('partner')(_toggle_store_open))(store_id)


def _toggle_store_open(store_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    is_open = bool(data.get('isOpen', True))
    now = _now_iso()
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'UPDATE partner_stores SET is_open = {PH}, updated_at = {PH} WHERE id = {PH} AND owner_partner_id = {PH} RETURNING *',
            (is_open, now, store_id, str(request.user_id)),
        )
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Store not found'}), 404
        store = s.dict_from_row(row)
        conn.commit()
    return jsonify({'success': True, 'store': store})


@partner_bp.route('/api/partner/master-products', methods=['GET'])
def get_master_products():
    s = _srv()
    return s.require_auth(s.require_app('partner')(_get_master_products))()


def _get_master_products():
    s = _srv()
    PH = s.PH
    cat = normalize_skill_slug(request.args.get('category') or '')
    with s.get_db() as (cursor, _):
        if cat:
            cursor.execute(
                f'SELECT * FROM master_products WHERE is_active = TRUE AND category = {PH} ORDER BY name',
                (cat,),
            )
        else:
            cursor.execute('SELECT * FROM master_products WHERE is_active = TRUE ORDER BY category, name')
        items = [s.dict_from_row(r) for r in cursor.fetchall()]
    return jsonify({'success': True, 'products': items})


@partner_bp.route('/api/partner/stores/<int:store_id>/products', methods=['GET', 'POST'])
def manage_store_products(store_id):
    s = _srv()
    return s.require_auth(s.require_app('partner')(_manage_store_products))(store_id)


def _manage_store_products(store_id):
    s = _srv()
    PH = s.PH
    if request.method == 'GET':
        with s.get_db() as (cursor, _):
            cursor.execute(
                f'SELECT * FROM store_products WHERE store_id = {PH} ORDER BY name',
                (store_id,),
            )
            products = [s.dict_from_row(r) for r in cursor.fetchall()]
        return jsonify({'success': True, 'products': products})

    data = request.get_json(silent=True) or {}
    items = data.get('products') or [data]
    now = _now_iso()
    saved = []
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'SELECT id, category FROM partner_stores WHERE id = {PH} AND owner_partner_id = {PH}',
            (store_id, str(request.user_id)),
        )
        store_row = cursor.fetchone()
        if not store_row:
            return jsonify({'success': False, 'message': 'Store not owned by you'}), 403
        store_cat = s.dict_from_row(store_row)['category']

        for p in items:
            name = (p.get('name') or '').strip()
            unit = (p.get('unit') or '1 pc').strip()
            price = float(p.get('price') or 0)
            in_stock = bool(p.get('inStock', True))
            master_id = p.get('masterProductId')
            cat = normalize_skill_slug(p.get('category') or store_cat)
            if not name or price <= 0:
                continue
            cursor.execute(
                f'''
                INSERT INTO store_products
                    (store_id, master_product_id, name, category, unit, price, in_stock, image_url, created_at, updated_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                RETURNING *
                ''',
                (store_id, master_id, name, cat, unit, price, in_stock, p.get('imageUrl'), now, now),
            )
            saved.append(s.dict_from_row(cursor.fetchone()))
        conn.commit()
    return jsonify({'success': True, 'products': saved}), 201


@partner_bp.route('/api/poster/stores/nearby', methods=['GET'])
def get_nearby_partner_stores():
    """Strictly return verified, open partner stores within 1.0 km, ranked by acceptance score."""
    s = _srv()
    return s.require_auth(s.require_app('poster')(_get_nearby_partner_stores))()


def _get_nearby_partner_stores():
    s = _srv()
    PH = s.PH
    lat = request.args.get('lat', type=float)
    lng = request.args.get('lng', type=float)
    category = normalize_skill_slug(request.args.get('category') or '')
    if lat is None or lng is None:
        return jsonify({'success': False, 'message': 'Delivery lat and lng are required.'}), 400

    with s.get_db() as (cursor, conn):
        _ensure_garage_vehicle_types_column(cursor, conn)
        sql = '''
            SELECT id, owner_partner_id, store_name, category, address, lat, lng,
                   open_time, close_time, reliability_score, consecutive_accepts,
                   accepted_count, rejected_count, rating, garage_vehicle_types
            FROM partner_stores
            WHERE is_verified = TRUE AND is_open = TRUE
        '''
        params = []
        if category and category != 'all':
            sql += f' AND category = {PH}'
            params.append(category)
        cursor.execute(sql, tuple(params))
        rows = [s.dict_from_row(r) for r in cursor.fetchall()]

        results = []
        for st in rows:
            if (st.get('category') or '').lower() == 'garage':
                st['garageVehicleTypes'] = _parse_garage_vehicle_types(st.get('garage_vehicle_types'))
            if st.get('lat') is None or st.get('lng') is None:
                continue
            dist = haversine_km(lat, lng, float(st['lat']), float(st['lng']))
            if dist <= MAX_STORE_RADIUS_KM:
                rel = float(st.get('reliability_score') or 80.0)
                rat = float(st.get('rating') or 4.8)
                rank_score = (rel * 0.65) + (rat * 7.0) - (dist * 3.0)
                st['distanceKm'] = round(dist, 2)
                st['rankScore'] = round(rank_score, 2)
                results.append(st)

        results.sort(key=lambda x: x['rankScore'], reverse=True)

        if not results:
            try:
                cursor.execute(
                    f'INSERT INTO unserved_store_searches (user_id, lat, lng, category, created_at) VALUES ({PH}, {PH}, {PH}, {PH}, {PH})',
                    (str(request.user_id), lat, lng, category or 'all', _now_iso()),
                )
                conn.commit()
            except Exception:
                pass

    return jsonify({'success': True, 'radiusKm': MAX_STORE_RADIUS_KM, 'stores': results})


@partner_bp.route('/api/poster/stores/<int:store_id>/products', methods=['GET'])
def get_store_products_for_poster(store_id):
    s = _srv()
    return s.require_auth(s.require_app('poster')(_get_store_products_for_poster))(store_id)


def _get_store_products_for_poster(store_id):
    s = _srv()
    PH = s.PH
    drop_lat = request.args.get('lat', type=float)
    drop_lng = request.args.get('lng', type=float)
    with s.get_db() as (cursor, _):
        cursor.execute(
            f'SELECT * FROM partner_stores WHERE id = {PH} AND is_verified = TRUE',
            (store_id,),
        )
        st = cursor.fetchone()
        if not st:
            return jsonify({'success': False, 'message': 'Verified partner store not found'}), 404
        store_dict = s.dict_from_row(st)
        if drop_lat is not None and drop_lng is not None:
            if store_dict.get('lat') is None or store_dict.get('lng') is None:
                return jsonify({'success': False, 'message': 'Store location unavailable.', 'products': []}), 403
            dist = haversine_km(drop_lat, drop_lng, float(store_dict['lat']), float(store_dict['lng']))
            if dist > MAX_STORE_RADIUS_KM:
                return jsonify({
                    'success': False,
                    'message': f'Store is {dist:.1f} km away, outside the {MAX_STORE_RADIUS_KM:.0f} km delivery radius.',
                    'products': [],
                }), 403
        cursor.execute(
            f'SELECT * FROM store_products WHERE store_id = {PH} AND in_stock = TRUE ORDER BY name',
            (store_id,),
        )
        products = [s.dict_from_row(r) for r in cursor.fetchall()]
    return jsonify({'success': True, 'store': store_dict, 'products': products})


# ==========================================================
# PREPAID CHECKOUT, 120s ALARM FALLBACK & TWO-STAGE ESCROW
# ==========================================================

def _compute_quote(cursor, store_id: int, items_req: list, drop_lat: float, drop_lng: float):
    """Server-side calculation of items_amount, delivery_fee, poster_platform_fee, total_paid."""
    s = _srv()
    PH = s.PH
    cursor.execute(
        f'SELECT * FROM partner_stores WHERE id = {PH} AND is_verified = TRUE AND is_open = TRUE',
        (store_id,),
    )
    st_row = cursor.fetchone()
    if not st_row:
        return None, 'Selected partner store is not open or verified.'
    store = s.dict_from_row(st_row)
    dist_km = haversine_km(float(store['lat']), float(store['lng']), float(drop_lat), float(drop_lng))
    if dist_km > MAX_STORE_RADIUS_KM:
        return None, f'Store is {dist_km:.1f} km away, outside the strict {MAX_STORE_RADIUS_KM:.0f} km radius.'

    locked_items = []
    items_amount = 0.0
    for req_item in items_req:
        prod_id = req_item.get('productId') or req_item.get('id')
        qty = int(req_item.get('quantity') or 1)
        if qty <= 0 or not prod_id:
            continue
        cursor.execute(
            f'SELECT * FROM store_products WHERE id = {PH} AND store_id = {PH} AND in_stock = TRUE',
            (prod_id, store_id),
        )
        p_row = cursor.fetchone()
        if not p_row:
            return None, f'Product #{prod_id} is out of stock at {store["store_name"]}.'
        prod = s.dict_from_row(p_row)
        unit_price = float(prod['price'])
        line_total = round(unit_price * qty, 2)
        items_amount += line_total
        locked_items.append({
            'productId': prod['id'],
            'masterProductId': prod.get('master_product_id'),
            'name': prod['name'],
            'unit': prod['unit'],
            'quantity': qty,
            'unitPrice': unit_price,
            'lineTotal': line_total,
        })

    if not locked_items:
        return None, 'Select at least one in-stock item.'

    items_subtotal = round(items_amount, 2)
    gst_enabled = bool(store.get('gst_enabled', False))
    gst_rate = float(store.get('gst_rate') or (5.0 if gst_enabled else 0.0))
    gst_amount = round(items_subtotal * (gst_rate / 100.0), 2) if gst_enabled and gst_rate > 0 else 0.0
    items_amount = round(items_subtotal + gst_amount, 2)
    delivery_fee = round(max(30.0, 25.0 + dist_km * 10.0), 2)
    poster_fee = POSTER_PLATFORM_FEE
    total_paid = round(items_amount + delivery_fee + poster_fee, 2)
    return {
        'store': store,
        'distanceKm': round(dist_km, 2),
        'items': locked_items,
        'itemsSubtotal': items_subtotal,
        'gstEnabled': gst_enabled,
        'gstRate': gst_rate,
        'gstAmount': gst_amount,
        'itemsAmount': items_amount,
        'deliveryFee': delivery_fee,
        'posterPlatformFee': poster_fee,
        'totalPaid': total_paid,
    }, None


@partner_bp.route('/api/poster/store-orders/quote', methods=['POST'])
def quote_store_order():
    s = _srv()
    return s.require_auth(s.require_app('poster')(_quote_store_order))()


def _quote_store_order():
    s = _srv()
    data = request.get_json(silent=True) or {}
    store_id = data.get('storeId')
    items = data.get('items') or []
    drop_lat = data.get('dropLat')
    drop_lng = data.get('dropLng')
    if not store_id or drop_lat is None or drop_lng is None:
        return jsonify({'success': False, 'message': 'storeId, dropLat, and dropLng are required.'}), 400

    with s.get_db() as (cursor, _):
        quote, err = _compute_quote(cursor, int(store_id), items, float(drop_lat), float(drop_lng))
    if err:
        return jsonify({'success': False, 'message': err}), 400
    return jsonify({'success': True, 'quote': quote})


@partner_bp.route('/api/poster/store-orders/create-razorpay-order', methods=['POST'])
def create_store_razorpay_order():
    s = _srv()
    return s.require_auth(s.require_app('poster')(_create_store_razorpay_order))()


def _create_store_razorpay_order():
    s = _srv()
    data = request.get_json(silent=True) or {}
    store_id = data.get('storeId')
    items = data.get('items') or []
    drop_lat = data.get('dropLat')
    drop_lng = data.get('dropLng')
    if not store_id or drop_lat is None or drop_lng is None:
        return jsonify({'success': False, 'message': 'storeId, dropLat, and dropLng are required.'}), 400

    with s.get_db() as (cursor, _):
        quote, err = _compute_quote(cursor, int(store_id), items, float(drop_lat), float(drop_lng))
    if err:
        return jsonify({'success': False, 'message': err}), 400

    amount_paise = int(round(quote['totalPaid'] * 100))
    import razorpay
    client = razorpay.Client(auth=(s.config.RAZORPAY_KEY_ID, s.config.RAZORPAY_KEY_SECRET))
    rzp_order = client.order.create({
        'amount': amount_paise,
        'currency': 'INR',
        'receipt': f'wm_store_{request.user_id}_{int(time.time())}',
        'payment_capture': 1,
    })
    return jsonify({
        'success': True,
        'razorpayOrderId': rzp_order['id'],
        'razorpayKeyId': s.config.RAZORPAY_KEY_ID,
        'amountPaise': amount_paise,
        'quote': quote,
    })


def _notify_store_new_order(store_owner_id: str, store_id: int, store_order_id: int, task_id: int, items: list, items_total: float, expires_at: str, is_garage: bool = False):
    s = _srv()
    payload = {
        'type': 'new_store_order',
        'storeId': str(store_id),
        'storeOrderId': str(store_order_id),
        'taskId': str(task_id),
        'itemsTotal': str(items_total),
        'offerExpiresAt': expires_at,
        'itemsJson': json.dumps(items),
    }
    try:
        s.socketio.emit('new_store_order', payload, room=f'store_{store_id}')
        s.socketio.emit('new_store_order', payload, room=f'user_{store_owner_id}')
    except Exception:
        pass
    title = 'New Vehicle Service Request! 🔧' if is_garage else 'New Store Order! 🔔'
    body = (
        f'₹{items_total:.0f} • Tap to accept within 120s.'
        if is_garage
        else f'{len(items)} item(s) • ₹{items_total:.0f}. Tap to accept within 120s.'
    )
    s.send_fcm_to_user(
        store_owner_id,
        title,
        body,
        data=payload,
        channel='workmate4u_store_alarm',
        app_type='partner',
    )


@partner_bp.route('/api/poster/store-orders/checkout', methods=['POST'])
def checkout_store_order():
    """Verify upfront Razorpay or Poster-wallet payment, create prepaid task + escrow, and ring Store alarm."""
    s = _srv()
    return s.require_auth(s.require_app('poster')(_checkout_store_order))()


def _checkout_store_order():
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    store_id = int(data.get('storeId') or 0)
    items = data.get('items') or []
    drop_lat = data.get('dropLat')
    drop_lng = data.get('dropLng')
    drop_address = (data.get('dropAddress') or '').strip()
    payment_method = (data.get('paymentMethod') or 'razorpay').strip().lower()
    rzp_order_id = data.get('razorpayOrderId')
    rzp_payment_id = data.get('razorpayPaymentId')
    rzp_signature = data.get('razorpaySignature')

    if not store_id or drop_lat is None or drop_lng is None or not drop_address:
        return jsonify({'success': False, 'message': 'storeId, dropLat, dropLng, and dropAddress are required.'}), 400

    with s.get_db() as (cursor, conn):
        quote, err = _compute_quote(cursor, store_id, items, float(drop_lat), float(drop_lng))
        if err:
            return jsonify({'success': False, 'message': err}), 400

        store = quote['store']
        if str(store['owner_partner_id']) == str(request.user_id):
            return jsonify({'success': False, 'message': 'You cannot place an order from your own store.'}), 400

        total_paid = quote['totalPaid']
        if payment_method == 'razorpay':
            if not (rzp_order_id and rzp_payment_id and rzp_signature):
                return jsonify({'success': False, 'message': 'Razorpay payment verification fields are required.'}), 400
            expected_sig = hmac.new(
                s.config.RAZORPAY_KEY_SECRET.encode(),
                f'{rzp_order_id}|{rzp_payment_id}'.encode(),
                hashlib.sha256,
            ).hexdigest()
            if not hmac.compare_digest(expected_sig, rzp_signature):
                return jsonify({'success': False, 'message': 'Invalid Razorpay signature.'}), 400
            cursor.execute(
                f'SELECT task_id FROM task_escrow WHERE razorpay_payment_id = {PH} LIMIT 1',
                (rzp_payment_id,),
            )
            dup = cursor.fetchone()
            if dup:
                dup_tid = s.dict_from_row(dup)['task_id']
                return jsonify({
                    'success': True,
                    'alreadyProcessed': True,
                    'taskId': dup_tid,
                    'escrowHeld': total_paid,
                }), 200
        elif payment_method == 'wallet':
            poster_wallet = s.get_or_create_wallet(request.user_id, wallet_role='poster')
            if float(poster_wallet['balance']) < total_paid:
                return jsonify({'success': False, 'message': 'Insufficient Poster wallet balance.'}), 400
            new_bal = round(float(poster_wallet['balance']) - total_paid, 2)
            now_w = _now_iso()
            cursor.execute(
                f'UPDATE wallets SET balance = {PH}, total_spent = total_spent + {PH}, updated_at = {PH} WHERE id = {PH}',
                (new_bal, total_paid, now_w, poster_wallet['id']),
            )
            cursor.execute(
                f'''
                INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, created_at)
                VALUES ({PH}, {PH}, 'debit', {PH}, {PH}, {PH}, {PH})
                ''',
                (poster_wallet['id'], str(request.user_id), total_paid, new_bal, f'Prepaid store order at {store["store_name"]}', now_w),
            )
        else:
            return jsonify({'success': False, 'message': 'Unsupported paymentMethod'}), 400

        now_dt = datetime.datetime.now(datetime.timezone.utc)
        now = now_dt.isoformat()
        expires_at = (now_dt + datetime.timedelta(hours=12)).isoformat()
        offer_expires_at = (now_dt + datetime.timedelta(seconds=STORE_OFFER_TIMEOUT_SECONDS)).isoformat()

        task_cat = store['category'] if store['category'] in ('grocery', 'shopping') else 'shopping'
        title = (data.get('title') or f'{store["store_name"]} Order ({len(quote["items"])} items)').strip()
        desc = (data.get('description') or f'Deliver order from {store["store_name"]} to {drop_address}').strip()

        cursor.execute(
            f'''
            INSERT INTO tasks
                (title, description, category, location_lat, location_lng, location_address,
                 drop_location_lat, drop_location_lng, drop_location_address,
                 price, service_charge, posted_by, posted_at, expires_at, status,
                 store_id, order_type, is_prepaid, paid_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                    'pending_store_acceptance', {PH}, 'store_delivery', TRUE, {PH})
            RETURNING id
            ''',
            (
                title, desc, task_cat,
                float(store['lat']), float(store['lng']), store['address'],
                float(drop_lat), float(drop_lng), drop_address,
                quote['deliveryFee'], quote['posterPlatformFee'],
                str(request.user_id), now, expires_at,
                store_id, now,
            ),
        )
        task_id = s.dict_from_row(cursor.fetchone())['id']

        cursor.execute(
            f'''
            INSERT INTO store_orders
                (task_id, store_id, items_json, items_total, status, offer_expires_at,
                 fallback_attempt, tried_store_ids_json, created_at, updated_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, 'pending_store_acceptance', {PH}, 0, {PH}, {PH}, {PH})
            RETURNING id
            ''',
            (task_id, store_id, json.dumps(quote['items']), quote['itemsAmount'], offer_expires_at, json.dumps([store_id]), now, now),
        )
        store_order_id = s.dict_from_row(cursor.fetchone())['id']

        cursor.execute(
            f'''
            INSERT INTO task_escrow
                (task_id, poster_id, store_id, razorpay_order_id, razorpay_payment_id,
                 total_paid, items_amount, delivery_fee, poster_platform_fee,
                 partner_commission_pct, items_status, delivery_status, created_at, updated_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 12.00, 'held', 'held', {PH}, {PH})
            ''',
            (
                task_id, str(request.user_id), store_id, rzp_order_id, rzp_payment_id,
                total_paid, quote['itemsAmount'], quote['deliveryFee'], quote['posterPlatformFee'], now, now,
            ),
        )
        conn.commit()

    _notify_store_new_order(
        store['owner_partner_id'], store_id, store_order_id, task_id,
        quote['items'], quote['itemsAmount'], offer_expires_at,
    )
    return jsonify({
        'success': True,
        'taskId': task_id,
        'storeOrderId': store_order_id,
        'offerExpiresAt': offer_expires_at,
        'escrowHeld': total_paid,
    }), 201


@partner_bp.route('/api/poster/store-orders/verify-or-recover', methods=['POST'])
def verify_or_recover_store_order():
    """Recover a store order if Razorpay UPI/wallet payment succeeded while SDK callback dropped."""
    s = _srv()
    return s.require_auth(s.require_app('poster')(_verify_or_recover_store_order))()


def _verify_or_recover_store_order():
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    rzp_order_id = (data.get('razorpayOrderId') or '').strip()
    store_id = int(data.get('storeId') or 0)
    items = data.get('items') or []
    drop_lat = data.get('dropLat')
    drop_lng = data.get('dropLng')
    drop_address = (data.get('dropAddress') or '').strip()

    if not rzp_order_id:
        return jsonify({'success': False, 'message': 'razorpayOrderId is required.'}), 400

    with s.get_db() as (cursor, _):
        cursor.execute(
            f'SELECT task_id, total_paid FROM task_escrow WHERE razorpay_order_id = {PH} LIMIT 1',
            (rzp_order_id,),
        )
        existing = cursor.fetchone()
        if existing:
            ex = s.dict_from_row(existing)
            return jsonify({'success': True, 'recovered': True, 'taskId': ex['task_id'], 'escrowHeld': ex['total_paid']}), 200

    try:
        import razorpay
        client = razorpay.Client(auth=(s.config.RAZORPAY_KEY_ID, s.config.RAZORPAY_KEY_SECRET))
        payments_resp = client.order.payments(rzp_order_id)
        paid_item = None
        for p in (payments_resp.get('items') or []):
            if str(p.get('status') or '').lower() in ('captured', 'authorized'):
                paid_item = p
                break
        if not paid_item:
            return jsonify({'success': False, 'recovered': False, 'message': 'Payment not captured yet.'}), 200
        rzp_payment_id = paid_item['id']
    except Exception as e:
        return jsonify({'success': False, 'recovered': False, 'message': f'Unable to verify Razorpay order: {e}'}), 502

    if not store_id or drop_lat is None or drop_lng is None or not drop_address or not items:
        return jsonify({'success': False, 'recovered': False, 'message': 'Incomplete order recovery payload.'}), 400

    with s.get_db() as (cursor, conn):
        quote, err = _compute_quote(cursor, store_id, items, float(drop_lat), float(drop_lng))
        if err:
            return jsonify({'success': False, 'message': err}), 400
        store = quote['store']
        total_paid = quote['totalPaid']
        now_dt = datetime.datetime.now(datetime.timezone.utc)
        now = now_dt.isoformat()
        expires_at = (now_dt + datetime.timedelta(hours=12)).isoformat()
        offer_expires_at = (now_dt + datetime.timedelta(seconds=STORE_OFFER_TIMEOUT_SECONDS)).isoformat()
        task_cat = store['category'] if store['category'] in ('grocery', 'shopping') else 'shopping'
        title = f'{store["store_name"]} Order ({len(quote["items"])} items)'
        desc = f'Deliver order from {store["store_name"]} to {drop_address}'
        cursor.execute(
            f'''
            INSERT INTO tasks
                (title, description, category, location_lat, location_lng, location_address,
                 drop_location_lat, drop_location_lng, drop_location_address,
                 price, service_charge, posted_by, posted_at, expires_at, status,
                 store_id, order_type, is_prepaid, paid_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                    'pending_store_acceptance', {PH}, 'store_delivery', TRUE, {PH})
            RETURNING id
            ''',
            (
                title, desc, task_cat,
                float(store['lat']), float(store['lng']), store['address'],
                float(drop_lat), float(drop_lng), drop_address,
                quote['deliveryFee'], quote['posterPlatformFee'],
                str(request.user_id), now, expires_at,
                store_id, now,
            ),
        )
        task_id = s.dict_from_row(cursor.fetchone())['id']
        cursor.execute(
            f'''
            INSERT INTO store_orders
                (task_id, store_id, items_json, items_total, status, offer_expires_at,
                 fallback_attempt, tried_store_ids_json, created_at, updated_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, 'pending_store_acceptance', {PH}, 0, {PH}, {PH}, {PH})
            RETURNING id
            ''',
            (task_id, store_id, json.dumps(quote['items']), quote['itemsAmount'], offer_expires_at, json.dumps([store_id]), now, now),
        )
        store_order_id = s.dict_from_row(cursor.fetchone())['id']
        cursor.execute(
            f'''
            INSERT INTO task_escrow
                (task_id, poster_id, store_id, razorpay_order_id, razorpay_payment_id,
                 total_paid, items_amount, delivery_fee, poster_platform_fee,
                 partner_commission_pct, items_status, delivery_status, created_at, updated_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 12.00, 'held', 'held', {PH}, {PH})
            ''',
            (
                task_id, str(request.user_id), store_id, rzp_order_id, rzp_payment_id,
                total_paid, quote['itemsAmount'], quote['deliveryFee'], quote['posterPlatformFee'], now, now,
            ),
        )
        conn.commit()
    _notify_store_new_order(
        store['owner_partner_id'], store_id, store_order_id, task_id,
        quote['items'], quote['itemsAmount'], offer_expires_at,
    )
    return jsonify({
        'success': True,
        'recovered': True,
        'taskId': task_id,
        'storeOrderId': store_order_id,
        'offerExpiresAt': offer_expires_at,
        'escrowHeld': total_paid,
    }), 201


@partner_bp.route('/api/poster/garage-catalog', methods=['GET'])
def get_poster_garage_catalog():
    """Return garage service catalog items for the Poster app, optionally filtered by vehicleType."""
    s = _srv()
    PH = s.PH
    vtype = (request.args.get('vehicleType') or '').strip().lower()
    with s.get_db() as (cursor, _):
        cursor.execute(
            f"SELECT * FROM master_products WHERE is_active = TRUE AND LOWER(category) = 'garage' ORDER BY id ASC"
        )
        items = [s.dict_from_row(r) for r in cursor.fetchall()]
    if vtype in ('bike', 'scooty', 'car'):
        filtered = []
        for it in items:
            nm = (it.get('name') or '').lower()
            if vtype == 'bike' and ('scooty' in nm or nm.startswith('car ')):
                continue
            if vtype == 'scooty' and ('bike' in nm or nm.startswith('car ')):
                continue
            if vtype == 'car' and ('bike' in nm or 'scooty' in nm or '2-wheeler' in nm or 'chain ' in nm):
                continue
            filtered.append(it)
        items = filtered
    return jsonify({'success': True, 'items': items})


def notify_garage_partners_for_vehicle_task(
    task_id: int,
    poster_id: str,
    title: str,
    description: str,
    price: float,
    lat,
    lng,
    vehicle_type: str = '',
    brand: str = '',
    slot_label: str = '',
    services: list = None,
    material_option: str = '',
):
    """Create store_order offers and ring StoreOrderAlarmDialog on matching Garage Partner devices."""
    s = _srv()
    PH = s.PH
    vtype = (vehicle_type or '').strip().lower()
    if not vtype:
        low = f'{title} {description}'.lower()
        if 'scooty' in low or 'scooter' in low:
            vtype = 'scooty'
        elif 'car' in low:
            vtype = 'car'
        elif 'bike' in low or 'motorcycle' in low:
            vtype = 'bike'

    items_list = []
    if isinstance(services, list) and services:
        for sv in services:
            if isinstance(sv, dict):
                items_list.append({
                    'name': str(sv.get('name') or 'Vehicle Service'),
                    'unit': str(sv.get('unit') or '1 service'),
                    'quantity': int(sv.get('quantity') or 1),
                    'unitPrice': float(sv.get('price') or sv.get('unitPrice') or 0),
                    'lineTotal': float(sv.get('lineTotal') or sv.get('price') or 0),
                })
    if not items_list:
        items_list.append({
            'name': title or 'Vehicle Service',
            'unit': slot_label or '1 visit',
            'quantity': 1,
            'unitPrice': float(price or 0),
            'lineTotal': float(price or 0),
        })

    # Attach metadata to first item so StoreOrderAlarmDialog can display Vehicle/Brand/Slot cleanly
    items_list[0]['isGarageService'] = True
    if vtype:
        items_list[0]['vehicleType'] = vtype
    if brand:
        items_list[0]['brand'] = brand
    if slot_label:
        items_list[0]['slotLabel'] = slot_label
    if material_option:
        items_list[0]['materialOption'] = material_option

    now_dt = datetime.datetime.now(datetime.timezone.utc)
    now = now_dt.isoformat()
    offer_expires_at = (now_dt + datetime.timedelta(seconds=STORE_OFFER_TIMEOUT_SECONDS)).isoformat()

    try:
        with s.get_db() as (cursor, conn):
            _ensure_garage_vehicle_types_column(cursor, conn)
            cursor.execute(
                f"""
                SELECT ps.id, ps.owner_partner_id, ps.store_name, ps.lat, ps.lng, ps.garage_vehicle_types
                FROM partner_stores ps
                LEFT JOIN users u ON u.id = ps.owner_partner_id
                WHERE LOWER(ps.category) = 'garage'
                  AND (ps.is_verified = TRUE OR LOWER(COALESCE(u.partner_onboarding_status, '')) = 'verified')
                  AND COALESCE(ps.is_open, TRUE) = TRUE
                  AND ps.owner_partner_id != {PH}
                """,
                (str(poster_id),),
            )
            garages = [s.dict_from_row(r) for r in cursor.fetchall()]

            matched = []
            for g in garages:
                g_types = _parse_garage_vehicle_types(g.get('garage_vehicle_types'))
                if vtype and vtype not in g_types:
                    continue
                if lat is not None and lng is not None and g.get('lat') is not None and g.get('lng') is not None:
                    try:
                        dist = haversine_km(float(lat), float(lng), float(g['lat']), float(g['lng']))
                        if dist > 50.0:
                            continue
                    except Exception:
                        pass
                matched.append(g)

            for g in matched:
                sid = int(g['id'])
                cursor.execute(
                    f"""
                    INSERT INTO store_orders
                        (task_id, store_id, items_json, items_total, status, offer_expires_at,
                         fallback_attempt, tried_store_ids_json, created_at, updated_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, 'pending_store_acceptance', {PH}, 0, {PH}, {PH}, {PH})
                    RETURNING id
                    """,
                    (task_id, sid, json.dumps(items_list), float(price or 0), offer_expires_at, json.dumps([sid]), now, now),
                )
                so_id = s.dict_from_row(cursor.fetchone())['id']
                g['_store_order_id'] = so_id
            conn.commit()

        for g in matched:
            so_id = g.get('_store_order_id')
            if not so_id:
                continue
            _notify_store_new_order(
                str(g['owner_partner_id']),
                int(g['id']),
                int(so_id),
                int(task_id),
                items_list,
                float(price or 0),
                offer_expires_at,
                is_garage=True,
            )
    except Exception as e:
        print(f'[GARAGE] notify_garage_partners_for_vehicle_task error: {e}')


@partner_bp.route('/api/partner/stores/<int:store_id>/orders', methods=['GET'])
def list_store_orders(store_id):
    s = _srv()
    return s.require_auth(s.require_app('partner')(_list_store_orders))(store_id)


def _list_store_orders(store_id):
    s = _srv()
    PH = s.PH
    process_expired_store_offers()
    available_tasks = []
    with s.get_db() as (cursor, conn):
        _ensure_garage_vehicle_types_column(cursor, conn)
        cursor.execute(
            f'SELECT id, category, garage_vehicle_types, lat, lng FROM partner_stores WHERE id = {PH} AND owner_partner_id = {PH}',
            (store_id, str(request.user_id)),
        )
        store_row = cursor.fetchone()
        if not store_row:
            return jsonify({'success': False, 'message': 'Store not owned by you'}), 403
        store_info = s.dict_from_row(store_row)
        cursor.execute(
            f'''
            SELECT so.*, t.title, t.drop_location_address, t.accepted_by AS delivery_partner_id
            FROM store_orders so
            JOIN tasks t ON t.id = so.task_id
            WHERE so.store_id = {PH}
            ORDER BY so.created_at DESC
            LIMIT 50
            ''',
            (store_id,),
        )
        orders = [s.dict_from_row(r) for r in cursor.fetchall()]

        if (store_info.get('category') or '').lower() == 'garage':
            g_types = set(_parse_garage_vehicle_types(store_info.get('garage_vehicle_types')))
            # Filter orders strictly to matching vehicle types for this garage
            filtered_orders = []
            for o in orders:
                o_vtype = ''
                try:
                    raw_o = o.get('items_json')
                    parsed_o = json.loads(raw_o) if isinstance(raw_o, str) and raw_o else (raw_o if isinstance(raw_o, list) else [])
                    if parsed_o and isinstance(parsed_o[0], dict):
                        o_vtype = str(parsed_o[0].get('vehicleType') or '').strip().lower()
                except Exception:
                    pass
                if not o_vtype:
                    txt_o = str(o.get('title') or '').lower()
                    for cand in ('scooty', 'bike', 'car'):
                        if cand in txt_o:
                            o_vtype = cand
                            break
                if o_vtype and g_types and o_vtype not in g_types:
                    continue
                filtered_orders.append(o)
            orders = filtered_orders

            existing_active_task_ids = {
                int(o['task_id']) for o in orders
                if o.get('task_id') is not None and (o.get('status') or '').lower() == 'pending_store_acceptance'
            }
            cursor.execute(
                f'''
                SELECT t.id, t.title, t.description, t.price, t.location_address,
                       t.location_lat, t.location_lng, t.posted_at, t.posted_by,
                       u.name AS poster_name,
                       (SELECT so2.items_json FROM store_orders so2 WHERE so2.task_id = t.id ORDER BY so2.id DESC LIMIT 1) AS items_json
                FROM tasks t
                LEFT JOIN users u ON u.id = t.posted_by
                WHERE LOWER(t.category) = 'vehicle'
                  AND LOWER(COALESCE(t.order_type, '')) != 'store_delivery'
                  AND LOWER(t.status) IN ('active', 'open', 'posted')
                  AND t.posted_by != {PH}
                ORDER BY t.posted_at DESC
                LIMIT 30
                ''',
                (str(request.user_id),),
            )
            for r in cursor.fetchall():
                t = s.dict_from_row(r)
                if int(t['id']) in existing_active_task_ids:
                    continue
                vtype = ''
                parsed = []
                try:
                    raw_items = t.get('items_json')
                    parsed = json.loads(raw_items) if isinstance(raw_items, str) and raw_items else (raw_items if isinstance(raw_items, list) else [])
                    if parsed and isinstance(parsed[0], dict):
                        vtype = str(parsed[0].get('vehicleType') or '').strip().lower()
                except Exception:
                    pass
                if not vtype:
                    txt = f"{t.get('title') or ''} {t.get('description') or ''}".lower()
                    for cand in ('scooty', 'bike', 'car'):
                        if cand in txt:
                            vtype = cand
                            break
                if vtype and g_types and vtype not in g_types:
                    continue
                if store_info.get('lat') and store_info.get('lng') and t.get('location_lat') and t.get('location_lng'):
                    try:
                        dist = haversine_km(float(store_info['lat']), float(store_info['lng']), float(t['location_lat']), float(t['location_lng']))
                        if dist > 50.0:
                            continue
                        t['distanceKm'] = round(dist, 2)
                    except Exception:
                        pass
                if not parsed:
                    parsed = [{
                        'isGarageService': True,
                        'vehicleType': vtype,
                        'name': t.get('title') or 'Vehicle Service',
                        'unit': '1 service',
                        'quantity': 1,
                        'lineTotal': float(t.get('price') or 0),
                    }]
                    t['items_json'] = json.dumps(parsed)
                t['vehicleType'] = vtype
                available_tasks.append(t)

    return jsonify({'success': True, 'orders': orders, 'availableTasks': available_tasks})


@partner_bp.route('/api/partner/garage/tasks/<int:task_id>/accept', methods=['POST'])
def accept_garage_service_task(task_id):
    s = _srv()
    return s.require_auth(s.require_app('partner')(_accept_garage_service_task))(task_id)


def _accept_garage_service_task(task_id):
    s = _srv()
    PH = s.PH
    now = _now_iso()
    with s.get_db() as (cursor, conn):
        _ensure_garage_vehicle_types_column(cursor, conn)
        cursor.execute(
            f"SELECT id, store_name, is_verified, garage_vehicle_types FROM partner_stores WHERE owner_partner_id = {PH} AND LOWER(category) = 'garage' LIMIT 1",
            (str(request.user_id),),
        )
        st_row = cursor.fetchone()
        if not st_row:
            return jsonify({'success': False, 'message': 'Garage profile not found'}), 404
        store = s.dict_from_row(st_row)
        g_types = set(_parse_garage_vehicle_types(store.get('garage_vehicle_types')))
        cursor.execute(
            f"SELECT id, posted_by, status, price, category, title, description FROM tasks WHERE id = {PH} FOR UPDATE",
            (task_id,),
        )
        t_row = cursor.fetchone()
        if not t_row:
            return jsonify({'success': False, 'message': 'Task not found'}), 404
        task = s.dict_from_row(t_row)
        if (task.get('category') or '').lower() != 'vehicle':
            return jsonify({'success': False, 'message': 'Garage partners can only accept vehicle service tasks.'}), 403
        txt = f"{task.get('title') or ''} {task.get('description') or ''}".lower()
        vtype = next((c for c in ('scooty', 'bike', 'car') if c in txt), '')
        if vtype and g_types and vtype not in g_types:
            allowed_lbl = ', '.join(t.title() for t in sorted(g_types))
            return jsonify({'success': False, 'message': f'Your garage only accepts {allowed_lbl} tasks.'}), 403
        if (task.get('status') or '').lower() not in ('active', 'open', 'posted'):
            return jsonify({'success': False, 'message': 'This service request was already accepted by another garage.'}), 409

        cursor.execute(
            f"UPDATE tasks SET status = 'accepted', accepted_by = {PH}, accepted_at = {PH} WHERE id = {PH}",
            (str(request.user_id), now, task_id),
        )
        cursor.execute(
            f"UPDATE store_orders SET status = 'taken_by_other', updated_at = {PH} WHERE task_id = {PH} AND store_id != {PH}",
            (now, task_id, store['id']),
        )
        cursor.execute(
            f"SELECT id FROM store_orders WHERE task_id = {PH} AND store_id = {PH} LIMIT 1",
            (task_id, store['id']),
        )
        so_row = cursor.fetchone()
        if so_row:
            so_id = s.dict_from_row(so_row)['id']
            cursor.execute(
                f"UPDATE store_orders SET status = 'accepted_packing', accepted_at = {PH}, updated_at = {PH} WHERE id = {PH}",
                (now, now, so_id),
            )
        else:
            cursor.execute(
                f"""
                INSERT INTO store_orders
                    (task_id, store_id, items_json, items_total, status, offer_expires_at,
                     fallback_attempt, tried_store_ids_json, accepted_at, created_at, updated_at)
                VALUES ({PH}, {PH}, '[]', {PH}, 'accepted_packing', {PH}, 0, {PH}, {PH}, {PH}, {PH})
                """,
                (task_id, store['id'], float(task.get('price') or 0), now, json.dumps([store['id']]), now, now, now),
            )
        _apply_store_score_event(cursor, int(store['id']), accepted=True)
        conn.commit()
    try:
        s.socketio.emit('task_accepted', {'task_id': str(task_id), 'accepted_by': str(request.user_id)})
    except Exception:
        pass
    s.send_fcm_to_user(
        task['posted_by'],
        'Garage Accepted Your Service! 🔧',
        f'{store["store_name"]} accepted your vehicle service request.',
        data={'type': 'task_accepted', 'task_id': str(task_id)},
        app_type='poster',
    )
    return jsonify({'success': True, 'taskId': task_id})


def _apply_store_score_event(cursor, store_id: int, accepted: bool, is_timeout: bool = False):
    """Update reliability_score (+2 accept, +5 streak bonus every 5 consecutive accepts, -6 reject/timeout)."""
    s = _srv()
    PH = s.PH
    now = _now_iso()
    if accepted:
        cursor.execute(
            f'''
            UPDATE partner_stores
            SET consecutive_accepts = consecutive_accepts + 1,
                accepted_count = accepted_count + 1,
                reliability_score = LEAST(100.0, reliability_score + 2.0 + CASE WHEN (consecutive_accepts + 1) % 5 = 0 THEN 5.0 ELSE 0.0 END),
                updated_at = {PH}
            WHERE id = {PH}
            ''',
            (now, store_id),
        )
    else:
        col = 'timeout_count' if is_timeout else 'rejected_count'
        cursor.execute(
            f'''
            UPDATE partner_stores
            SET consecutive_accepts = 0,
                {col} = {col} + 1,
                reliability_score = GREATEST(0.0, reliability_score - 6.0),
                updated_at = {PH}
            WHERE id = {PH}
            ''',
            (now, store_id),
        )


def _fallback_or_refund_store_order(cursor, conn, order_row: dict, is_timeout: bool):
    """Re-route a rejected/timed-out store order to the next best 5 km store or refund Poster."""
    s = _srv()
    PH = s.PH
    now_dt = datetime.datetime.now(datetime.timezone.utc)
    now = now_dt.isoformat()

    old_store_id = int(order_row['store_id'])
    task_id = int(order_row['task_id'])
    _apply_store_score_event(cursor, old_store_id, accepted=False, is_timeout=is_timeout)

    tried_ids = json.loads(order_row.get('tried_store_ids_json') or '[]')
    if old_store_id not in tried_ids:
        tried_ids.append(old_store_id)
    attempt = int(order_row.get('fallback_attempt') or 0) + 1

    cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
    task = s.dict_from_row(cursor.fetchone())
    cursor.execute(f'SELECT * FROM partner_stores WHERE id = {PH}', (old_store_id,))
    old_store = s.dict_from_row(cursor.fetchone())
    cursor.execute(f'SELECT * FROM task_escrow WHERE task_id = {PH}', (task_id,))
    escrow = s.dict_from_row(cursor.fetchone())

    drop_lat = float(task['drop_location_lat'])
    drop_lng = float(task['drop_location_lng'])
    paid_items_amount = float(escrow['items_amount'])
    items = json.loads(order_row['items_json'])

    next_store = None
    if attempt <= MAX_STORE_FALLBACK_ATTEMPTS:
        cursor.execute(
            f'''
            SELECT * FROM partner_stores
            WHERE is_verified = TRUE AND is_open = TRUE AND category = {PH}
            ORDER BY reliability_score DESC, rating DESC
            ''',
            (old_store['category'],),
        )
        for cand in [s.dict_from_row(r) for r in cursor.fetchall()]:
            if int(cand['id']) in tried_ids:
                continue
            if str(cand['owner_partner_id']) == str(task['posted_by']):
                continue
            dist = haversine_km(drop_lat, drop_lng, float(cand['lat']), float(cand['lng']))
            if dist > MAX_STORE_RADIUS_KM:
                continue
            # Ensure candidate store carries items at <= paid_items_amount
            cand_quote, cand_err = _compute_quote(cursor, int(cand['id']), items, drop_lat, drop_lng)
            if not cand_err and cand_quote and cand_quote['itemsAmount'] <= paid_items_amount:
                next_store = (cand, cand_quote)
                break

    if next_store:
        cand, cand_quote = next_store
        new_store_id = int(cand['id'])
        tried_ids.append(new_store_id)
        new_expires = (now_dt + datetime.timedelta(seconds=STORE_OFFER_TIMEOUT_SECONDS)).isoformat()
        cursor.execute(
            f'''
            UPDATE store_orders
            SET store_id = {PH}, status = 'pending_store_acceptance', offer_expires_at = {PH},
                fallback_attempt = {PH}, tried_store_ids_json = {PH}, updated_at = {PH}
            WHERE id = {PH}
            ''',
            (new_store_id, new_expires, attempt, json.dumps(tried_ids), now, order_row['id']),
        )
        cursor.execute(
            f'UPDATE tasks SET store_id = {PH}, location_lat = {PH}, location_lng = {PH}, location_address = {PH} WHERE id = {PH}',
            (new_store_id, float(cand['lat']), float(cand['lng']), cand['address'], task_id),
        )
        cursor.execute(
            f'UPDATE task_escrow SET store_id = {PH}, updated_at = {PH} WHERE task_id = {PH}',
            (new_store_id, now, task_id),
        )
        conn.commit()
        _notify_store_new_order(
            cand['owner_partner_id'], new_store_id, order_row['id'], task_id,
            cand_quote['items'], cand_quote['itemsAmount'], new_expires,
        )
        return {'reassignedToStoreId': new_store_id, 'refunded': False}

    # No fallback store available -> cancel order & refund Poster wallet
    refund_amount = float(escrow['total_paid'])
    poster_wallet = s.get_or_create_wallet(escrow['poster_id'], wallet_role='poster')
    new_bal = round(float(poster_wallet['balance']) + refund_amount, 2)
    cursor.execute(
        f'UPDATE wallets SET balance = {PH}, updated_at = {PH} WHERE id = {PH}',
        (new_bal, now, poster_wallet['id']),
    )
    cursor.execute(
        f'''
        INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, task_id, created_at)
        VALUES ({PH}, {PH}, 'refund', {PH}, {PH}, {PH}, {PH}, {PH})
        ''',
        (poster_wallet['id'], str(escrow['poster_id']), refund_amount, new_bal, f'Auto-refund for task #{task_id} (no {MAX_STORE_RADIUS_KM:.0f} km store accepted)', task_id, now),
    )
    cursor.execute(
        f"UPDATE store_orders SET status = 'cancelled', updated_at = {PH} WHERE id = {PH}",
        (now, order_row['id']),
    )
    cursor.execute(
        f"UPDATE tasks SET status = 'cancelled' WHERE id = {PH}",
        (task_id,),
    )
    cursor.execute(
        f"UPDATE task_escrow SET items_status = 'refunded', delivery_status = 'refunded', updated_at = {PH} WHERE task_id = {PH}",
        (now, task_id),
    )
    conn.commit()
    s.send_fcm_to_user(
        escrow['poster_id'],
        'Store Order Refunded',
        f'Nearby partner stores could not accept order #{task_id}. ₹{refund_amount:.2f} refunded to your wallet.',
        data={'type': 'store_order_rejected', 'taskId': str(task_id)},
        app_type='poster',
    )
    return {'reassignedToStoreId': None, 'refunded': True, 'refundAmount': refund_amount}


@partner_bp.route('/api/partner/store-orders/<int:order_id>/respond', methods=['POST'])
def respond_store_order(order_id):
    s = _srv()
    return s.require_auth(s.require_app('partner')(_respond_store_order))(order_id)


def _respond_store_order(order_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    action = (data.get('action') or '').strip().lower()
    if action not in ('accept', 'reject'):
        return jsonify({'success': False, 'message': 'action must be accept or reject'}), 400

    now = _now_iso()
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'''
            SELECT so.*, ps.owner_partner_id, ps.store_name, t.category AS task_category, t.order_type AS task_order_type, t.status AS task_status
            FROM store_orders so
            JOIN partner_stores ps ON ps.id = so.store_id
            JOIN tasks t ON t.id = so.task_id
            WHERE so.id = {PH}
            FOR UPDATE
            ''',
            (order_id,),
        )
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Store order not found'}), 404
        order = s.dict_from_row(row)
        if str(order['owner_partner_id']) != str(request.user_id):
            return jsonify({'success': False, 'message': 'Not authorized for this store'}), 403
        if order['status'] != 'pending_store_acceptance':
            return jsonify({'success': False, 'message': f'Order already {order["status"]}'}), 409

        is_garage_task = (order.get('task_category') or '').lower() == 'vehicle' and (order.get('task_order_type') or '') != 'store_delivery'

        if action == 'accept':
            if is_garage_task:
                if (order.get('task_status') or '').lower() not in ('active', 'open', 'posted'):
                    return jsonify({'success': False, 'message': 'This service request was already accepted by another garage.'}), 409
                _apply_store_score_event(cursor, int(order['store_id']), accepted=True)
                cursor.execute(
                    f'''
                    UPDATE store_orders
                    SET status = 'accepted_packing', accepted_at = {PH}, updated_at = {PH}
                    WHERE id = {PH}
                    ''',
                    (now, now, order_id),
                )
                cursor.execute(
                    f"UPDATE store_orders SET status = 'taken_by_other', updated_at = {PH} WHERE task_id = {PH} AND id != {PH}",
                    (now, order['task_id'], order_id),
                )
                cursor.execute(
                    f"UPDATE tasks SET status = 'accepted', accepted_by = {PH}, accepted_at = {PH} WHERE id = {PH}",
                    (str(request.user_id), now, order['task_id']),
                )
                cursor.execute(f'SELECT posted_by FROM tasks WHERE id = {PH}', (order['task_id'],))
                poster_id = s.dict_from_row(cursor.fetchone())['posted_by']
                conn.commit()
                try:
                    s.socketio.emit('task_accepted', {'task_id': str(order['task_id']), 'accepted_by': str(request.user_id)})
                except Exception:
                    pass
                s.send_fcm_to_user(
                    poster_id,
                    'Garage Accepted Your Service! 🔧',
                    f'{order["store_name"]} accepted your vehicle service request.',
                    data={'type': 'task_accepted', 'task_id': str(order['task_id'])},
                    app_type='poster',
                )
                return jsonify({
                    'success': True,
                    'status': 'accepted',
                    'taskId': order['task_id'],
                })

            pickup_otp = ''.join(str(secrets.randbelow(10)) for _ in range(4))
            _apply_store_score_event(cursor, int(order['store_id']), accepted=True)
            cursor.execute(
                f'''
                UPDATE store_orders
                SET status = 'accepted_packing', pickup_otp = {PH}, accepted_at = {PH}, updated_at = {PH}
                WHERE id = {PH}
                ''',
                (pickup_otp, now, now, order_id),
            )
            cursor.execute(
                f"UPDATE tasks SET status = 'active' WHERE id = {PH}",
                (order['task_id'],),
            )
            cursor.execute(f'SELECT posted_by FROM tasks WHERE id = {PH}', (order['task_id'],))
            poster_id = s.dict_from_row(cursor.fetchone())['posted_by']
            conn.commit()

            s.send_fcm_to_user(
                poster_id,
                'Store Accepted Your Order! 🛍️',
                f'{order["store_name"]} is packing your order. Assigning a Delivery Partner now.',
                data={'type': 'store_order_accepted', 'taskId': str(order['task_id'])},
                app_type='poster',
            )
            return jsonify({
                'success': True,
                'status': 'accepted_packing',
                'pickupOtp': pickup_otp,
                'taskId': order['task_id'],
            })

        if is_garage_task:
            cursor.execute(
                f"UPDATE store_orders SET status = 'rejected', updated_at = {PH} WHERE id = {PH}",
                (now, order_id),
            )
            conn.commit()
            return jsonify({'success': True, 'status': 'rejected'})

        outcome = _fallback_or_refund_store_order(cursor, conn, order, is_timeout=False)
        return jsonify({'success': True, 'status': 'rejected', **outcome})


@partner_bp.route('/api/partner/store-orders/<int:order_id>/pickup', methods=['POST'])
def mark_store_order_picked_up(order_id):
    """Stage 1 Settlement: Delivery Partner enters 4-digit Pickup OTP -> releases 100% items_amount to Store wallet."""
    s = _srv()
    return s.require_auth(s.require_app('partner')(_mark_store_order_picked_up))(order_id)


def _mark_store_order_picked_up(order_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    otp = (data.get('pickupOtp') or data.get('pickup_otp') or '').strip()
    now = _now_iso()

    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'''
            SELECT so.*, ps.owner_partner_id, ps.store_name, t.accepted_by, t.posted_by
            FROM store_orders so
            JOIN partner_stores ps ON ps.id = so.store_id
            JOIN tasks t ON t.id = so.task_id
            WHERE so.id = {PH}
            FOR UPDATE
            ''',
            (order_id,),
        )
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Store order not found'}), 404
        order = s.dict_from_row(row)

        if str(order.get('accepted_by')) != str(request.user_id):
            return jsonify({'success': False, 'message': 'Only the assigned Delivery Partner can mark pickup.'}), 403
        if order['status'] != 'accepted_packing':
            return jsonify({'success': False, 'message': f'Cannot pick up order in status {order["status"]}'}), 409
        if not otp or otp != str(order.get('pickup_otp') or ''):
            return jsonify({'success': False, 'message': 'Invalid 4-digit Pickup OTP from store.'}), 400

        cursor.execute(
            f'SELECT * FROM task_escrow WHERE task_id = {PH} FOR UPDATE',
            (order['task_id'],),
        )
        escrow = s.dict_from_row(cursor.fetchone())
        if escrow['items_status'] != 'held':
            return jsonify({'success': False, 'message': 'Items payment already processed.'}), 409

        items_amount = float(escrow['items_amount'])
        store_owner_id = str(order['owner_partner_id'])
        store_wallet = s.get_or_create_wallet(store_owner_id, wallet_role='store')
        new_store_bal = round(float(store_wallet['balance']) + items_amount, 2)

        cursor.execute(
            f'''
            UPDATE wallets
            SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH}
            WHERE id = {PH}
            ''',
            (new_store_bal, items_amount, now, store_wallet['id']),
        )
        cursor.execute(
            f'''
            INSERT INTO wallet_transactions
                (wallet_id, user_id, type, amount, balance_after, description, task_id, created_at)
            VALUES ({PH}, {PH}, 'credit', {PH}, {PH}, {PH}, {PH}, {PH})
            ''',
            (
                store_wallet['id'], store_owner_id, items_amount, new_store_bal,
                f'100% Store payout (0% margin) for Order #{order_id} (Task #{order["task_id"]})',
                order['task_id'], now,
            ),
        )
        cursor.execute(
            f"UPDATE store_orders SET status = 'picked_up', picked_up_at = {PH}, updated_at = {PH} WHERE id = {PH}",
            (now, now, order_id),
        )
        cursor.execute(
            f"UPDATE task_escrow SET items_status = 'released_to_store', items_released_at = {PH}, partner_id = {PH}, updated_at = {PH} WHERE task_id = {PH}",
            (now, str(request.user_id), now, order['task_id']),
        )
        conn.commit()

    s.send_fcm_to_user(
        order['owner_partner_id'],
        'Store Payout Credited! 💰',
        f'Order #{order_id} picked up. ₹{items_amount:.2f} credited to your Store wallet.',
        data={'type': 'order_picked_up', 'taskId': str(order['task_id'])},
        app_type='partner',
    )
    return jsonify({'success': True, 'storeCredited': items_amount, 'newStoreWalletBalance': new_store_bal})


def _release_delivery_escrow_locked(cursor, escrow: dict, now: str):
    """Atomic Stage 2 Settlement: 88% delivery_fee -> Partner wallet, 12% + poster_fee -> Platform wallet."""
    s = _srv()
    PH = s.PH
    delivery_fee = float(escrow['delivery_fee'])
    poster_fee = float(escrow.get('poster_platform_fee') or 0)
    commission = round(delivery_fee * PARTNER_COMMISSION_RATE, 2)
    partner_net = round(delivery_fee - commission, 2)

    partner_id = str(escrow['partner_id'])
    partner_wallet = s.get_or_create_wallet(partner_id, wallet_role='partner')
    new_partner_bal = round(float(partner_wallet['balance']) + partner_net, 2)

    cursor.execute(
        f'''
        UPDATE wallets
        SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH}
        WHERE id = {PH}
        ''',
        (new_partner_bal, partner_net, now, partner_wallet['id']),
    )
    cursor.execute(
        f'''
        INSERT INTO wallet_transactions
            (wallet_id, user_id, type, amount, balance_after, description, task_id, created_at)
        VALUES ({PH}, {PH}, 'credit', {PH}, {PH}, {PH}, {PH}, {PH})
        ''',
        (
            partner_wallet['id'], partner_id, partner_net, new_partner_bal,
            f'Delivery payout for Task #{escrow["task_id"]} (₹{delivery_fee:.2f} - 12% commission ₹{commission:.2f})',
            escrow['task_id'], now,
        ),
    )

    platform_income = round(commission + poster_fee, 2)
    platform_wallet = s.get_or_create_wallet('1', wallet_role='poster')
    new_plat_bal = round(float(platform_wallet['balance']) + platform_income, 2)
    cursor.execute(
        f'''
        UPDATE wallets
        SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH}
        WHERE id = {PH}
        ''',
        (new_plat_bal, platform_income, now, platform_wallet['id']),
    )
    cursor.execute(
        f'''
        INSERT INTO wallet_transactions
            (wallet_id, user_id, type, amount, balance_after, description, task_id, created_at)
        VALUES ({PH}, '1', 'commission', {PH}, {PH}, {PH}, {PH}, {PH})
        ''',
        (
            platform_wallet['id'], platform_income, new_plat_bal,
            f'12% delivery commission (₹{commission:.2f}) + poster fee (₹{poster_fee:.2f}) for Task #{escrow["task_id"]}',
            escrow['task_id'], now,
        ),
    )

    cursor.execute(
        f'''
        UPDATE task_escrow
        SET delivery_status = 'released_to_partner', delivery_released_at = {PH}, updated_at = {PH}
        WHERE id = {PH}
        ''',
        (now, now, escrow['id']),
    )
    cursor.execute(
        f"UPDATE tasks SET status = 'paid', verified_at = {PH}, payment_released_at = {PH} WHERE id = {PH}",
        (now, now, escrow['task_id']),
    )
    return {'partnerNet': partner_net, 'commission': commission, 'partnerId': partner_id}


@partner_bp.route('/api/poster/tasks/<int:task_id>/confirm-received', methods=['POST'])
def poster_confirm_received(task_id):
    """Poster verifies proof and clicks 'Received' -> releases 88% delivery fee to Delivery Partner."""
    s = _srv()
    return s.require_auth(s.require_app('poster')(_poster_confirm_received))(task_id)


def _poster_confirm_received(task_id):
    s = _srv()
    PH = s.PH
    now = _now_iso()
    with s.get_db() as (cursor, conn):
        cursor.execute(f'SELECT * FROM task_escrow WHERE task_id = {PH} FOR UPDATE', (task_id,))
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Escrow record not found'}), 404
        escrow = s.dict_from_row(row)
        if str(escrow['poster_id']) != str(request.user_id):
            return jsonify({'success': False, 'message': 'Not authorized'}), 403
        if escrow['delivery_status'] != 'held':
            return jsonify({'success': False, 'message': f'Delivery payout already {escrow["delivery_status"]}'}), 409
        if not escrow.get('partner_id'):
            return jsonify({'success': False, 'message': 'No Delivery Partner assigned yet.'}), 400

        res = _release_delivery_escrow_locked(cursor, escrow, now)
        conn.commit()

    s.send_fcm_to_user(
        res['partnerId'],
        'Delivery Payment Received! 💸',
        f'Poster confirmed delivery for Task #{task_id}. ₹{res["partnerNet"]:.2f} (after 12% fee) credited!',
        data={'type': 'payment_released', 'taskId': str(task_id)},
        app_type='partner',
    )
    return jsonify({'success': True, **res})


@partner_bp.route('/api/tasks/<int:task_id>/dispute-escrow', methods=['POST'])
def dispute_delivery_escrow(task_id):
    """Pause the 24-hour auto-release timer when Poster reports an issue."""
    s = _srv()
    return s.require_auth(s.require_app('poster')(_dispute_delivery_escrow))(task_id)


def _dispute_delivery_escrow(task_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    reason = (data.get('reason') or 'Delivery issue reported').strip()
    now = _now_iso()
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'''
            UPDATE task_escrow
            SET disputed_at = {PH}, dispute_reason = {PH}, updated_at = {PH}
            WHERE task_id = {PH} AND poster_id = {PH} AND delivery_status = 'held'
            RETURNING id
            ''',
            (now, reason, now, task_id, str(request.user_id)),
        )
        if not cursor.fetchone():
            return jsonify({'success': False, 'message': 'Active held escrow not found'}), 404
        conn.commit()
    return jsonify({'success': True, 'message': 'Auto-release paused pending support review.'})


# ==========================================================
# BACKGROUND SWEEPERS: 120s STORE TIMEOUT + 24h AUTO-RELEASE
# ==========================================================

def process_expired_store_offers():
    """Find expired pending_store_acceptance offers (>120s) and route to fallback 5km stores."""
    s = _srv()
    PH = s.PH
    now = _now_iso()
    try:
        with s.get_db() as (cursor, conn):
            cursor.execute(
                f'''
                SELECT * FROM store_orders
                WHERE status = 'pending_store_acceptance' AND offer_expires_at <= {PH}
                FOR UPDATE SKIP LOCKED
                ''',
                (now,),
            )
            expired_rows = [s.dict_from_row(r) for r in cursor.fetchall()]
            for order_row in expired_rows:
                _fallback_or_refund_store_order(cursor, conn, order_row, is_timeout=True)
    except Exception as e:
        print(f'[StoreOfferSweep] Warning: {e}')


def process_due_escrow_releases():
    """Auto-release delivery fee to Partner 24h after proof upload if no dispute was filed."""
    s = _srv()
    PH = s.PH
    now = _now_iso()
    try:
        with s.get_db() as (cursor, conn):
            cursor.execute(
                f'''
                SELECT * FROM task_escrow
                WHERE delivery_status = 'held'
                  AND auto_release_at IS NOT NULL
                  AND auto_release_at <= {PH}
                  AND disputed_at IS NULL
                FOR UPDATE SKIP LOCKED
                ''',
                (now,),
            )
            due_rows = [s.dict_from_row(r) for r in cursor.fetchall()]
            for escrow in due_rows:
                if not escrow.get('partner_id'):
                    continue
                res = _release_delivery_escrow_locked(cursor, escrow, now)
                conn.commit()
                s.send_fcm_to_user(
                    res['partnerId'],
                    'Auto-Released Delivery Payout! 💸',
                    f'24h confirmation window passed for Task #{escrow["task_id"]}. ₹{res["partnerNet"]:.2f} credited!',
                    data={'type': 'payment_released', 'taskId': str(escrow['task_id'])},
                    app_type='partner',
                )
    except Exception as e:
        print(f'[EscrowSweep] Warning: {e}')


_sweeper_started = False


def start_marketplace_sweeper():
    """Start daemon loop that handles 120s store timeouts and 24h escrow auto-releases."""
    global _sweeper_started
    if _sweeper_started:
        return
    _sweeper_started = True

    def _loop():
        time.sleep(5)
        tick = 0
        while True:
            try:
                process_expired_store_offers()
                if tick % 12 == 0:  # Every ~2 minutes check 24h auto-releases
                    process_due_escrow_releases()
            except Exception as exc:
                print(f'[MarketplaceSweeper] Loop warning: {exc}')
            tick += 1
            time.sleep(10)

    threading.Thread(target=_loop, daemon=True, name='marketplace-sweeper').start()
