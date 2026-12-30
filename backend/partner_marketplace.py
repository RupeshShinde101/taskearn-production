"""Partner verification, Store 5 km discovery, 120s alarm fallback, and two-stage Razorpay escrow."""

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

VEHICLE_TASK_CATEGORY_ALIASES = {
    'grocery': 'grocery',
    'groceries': 'grocery',
    'grocery_and_shopping': 'grocery',
    'grocery_shopping': 'grocery',
    'kirana': 'grocery',
    'vegetables': 'grocery',
    'vegetable_shop': 'grocery',
    'fruits': 'grocery',
    'fruits_and_vegetables': 'grocery',
    'dairy': 'grocery',
    'bakery': 'grocery',
    'shopping': 'shopping',
    'shopping_and_errands': 'shopping',
    'shopping_errands': 'shopping',
    'errands': 'shopping',
    'clothes': 'shopping',
    'clothing': 'shopping',
    'retail': 'shopping',
    'medicine': 'delivery',
    'pharmacy': 'delivery',
    'food_delivery': 'delivery',
    'delivery': 'delivery',
    'delivery_and_pickup': 'delivery',
    'delivery_pickup': 'delivery',
    'pickup_and_delivery': 'delivery',
    'pickup': 'delivery',
    'courier': 'delivery',
    'parcel': 'delivery',
    'moving': 'moving_packing',
    'moving_packing': 'moving_packing',
    'moving_and_packing': 'moving_packing',
    'moving_packaging': 'moving_packing',
    'moving_and_packaging': 'moving_packing',
    'packers_and_movers': 'moving_packing',
    'shifting': 'moving_packing',
    'driving': 'driving',
    'driver': 'driving',
    'ride': 'driving',
}


def resolve_canonical_task_category(task_category: str, task_title: str = '', task_desc: str = '') -> str:
    """Resolve raw task category (e.g. 'Grocery & Shopping', 'Delivery & Pickup') into a canonical gate slug."""
    slug = normalize_skill_slug(task_category or 'other')
    if slug in VEHICLE_TASK_CATEGORY_ALIASES:
        return VEHICLE_TASK_CATEGORY_ALIASES[slug]
    if slug in ('other', 'errands', 'task', 'general'):
        text = f'{task_title} {task_desc}'.lower()
        if any(k in text for k in ('grocery', 'kirana', 'vegetable', 'milk', 'supermarket')):
            return 'grocery'
        if any(k in text for k in ('shopping', 'buy ', 'store ', 'mall')):
            return 'shopping'
        if any(k in text for k in ('deliver', 'parcel', 'courier', 'pickup', 'drop')):
            return 'delivery'
        if any(k in text for k in ('moving', 'packing', 'shifting', 'relocation')):
            return 'moving_packing'
        if any(k in text for k in ('drive', 'driver', 'cab', 'taxi')):
            return 'driving'
    return slug

# Home & Repair categories requiring KYC + Physical Onboarding + Per-Skill Verification
SKILL_GATED_CATEGORIES = {
    'cleaning', 'cooking', 'laundry', 'household', 'plumbing', 'electrician',
    'electrical', 'carpentry', 'painting', 'repair', 'home', 'gardening',
    'pet_care', 'child_care', 'babysitting', 'elder_care', 'tech_support', 'beauty',
    'vehicle', 'garage',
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
    'vehicle': {'vehicle', 'garage', 'vehicle_repair', 'garage_&_vehicle_services'},
    'garage': {'vehicle', 'garage', 'vehicle_repair', 'garage_&_vehicle_services'},
}

MAX_STORE_RADIUS_KM = 1.0
STORE_OFFER_TIMEOUT_SECONDS = 120
MAX_STORE_FALLBACK_ATTEMPTS = 3
PARTNER_COMMISSION_RATE = 0.12

GARAGE_VEHICLE_TYPES_VALID = ('bike', 'scooty', 'car')


def _ensure_garage_vehicle_types_column(cursor, conn):
    try:
        cursor.execute(
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS garage_vehicle_types TEXT DEFAULT '[\"bike\", \"scooty\", \"car\"]'"
        )
        conn.commit()
    except Exception:
        try:
            conn.rollback()
        except Exception:
            pass


def _parse_garage_vehicle_types(raw) -> list:
    if raw is None:
        return ['bike', 'scooty', 'car']
    items = raw
    if isinstance(raw, str):
        s_raw = raw.strip()
        if not s_raw:
            return ['bike', 'scooty', 'car']
        try:
            items = json.loads(s_raw)
        except Exception:
            items = [x.strip() for x in s_raw.split(',') if x.strip()]
    if not isinstance(items, list):
        return ['bike', 'scooty', 'car']
    cleaned = [str(x).strip().lower() for x in items if str(x).strip().lower() in GARAGE_VEHICLE_TYPES_VALID]
    return cleaned or ['bike', 'scooty', 'car']
POSTER_PLATFORM_FEE = 12.0
# Grocery & Shopping reduced pricing (incl. GST). Other categories stay at 12% / ₹12 flat.
GROCERY_PARTNER_COMMISSION_RATE = 0.10
GROCERY_POSTER_PLATFORM_FEE = 8.0
GROCERY_DELIVERY_FEE_MIN = 30.0
GROCERY_DELIVERY_FEE_BASE = 30.0
GROCERY_DELIVERY_FEE_PER_KM = 10.0
MULTI_STORE_CLUSTER_KM = 1.0
MULTI_STORE_BASE_FEE = 30.0
MULTI_STORE_PER_KM = 10.0
MULTI_STORE_EXTRA_STOP_FEE = 9.0
MULTI_STORE_PLATFORM_FEE = 5.0
AUTO_RELEASE_HOURS = 24


def normalize_vehicle_category(vehicle_type: str) -> str:
    """Normalize human vehicle label into 'bike' | 'auto' | 'car' | 'tempo'."""
    v = (vehicle_type or '').strip().lower()
    if any(k in v for k in ('tempo', 'truck', 'commercial', 'pickup', 'van', 'mini_truck', 'loader')):
        return 'tempo'
    if any(k in v for k in ('three', 'auto', 'rickshaw', '3w', '3-w')):
        return 'auto'
    if any(k in v for k in ('four', 'car', 'taxi', 'cab', 'sedan', 'hatchback', 'suv', '4w', '4-w')):
        return 'car'
    if any(k in v for k in ('two', 'bike', 'scooty', 'scooter', 'motorcycle', 'moped', 'cycle', 'ev', '2w', '2-w')):
        return 'bike'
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


_ROAD_DIST_CACHE = {}


def road_distance_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Actual road driving distance in km via OSRM, with cached 1.35x Haversine fallback."""
    straight = haversine_km(lat1, lng1, lat2, lng2)
    if straight <= 0.02:
        return round(straight, 2)
    key = (round(lat1, 4), round(lng1, 4), round(lat2, 4), round(lng2, 4))
    cached = _ROAD_DIST_CACHE.get(key)
    if cached is not None:
        return cached
    road_km = None
    try:
        import urllib.request
        url = (
            f'https://router.project-osrm.org/route/v1/driving/'
            f'{lng1:.6f},{lat1:.6f};{lng2:.6f},{lat2:.6f}?overview=false'
        )
        req = urllib.request.Request(url, headers={'User-Agent': 'Workmate4u/1.0'})
        with urllib.request.urlopen(req, timeout=2.5) as resp:
            payload = json.loads(resp.read().decode('utf-8'))
            routes = payload.get('routes') or []
            if routes and routes[0].get('distance') is not None:
                road_km = round(float(routes[0]['distance']) / 1000.0, 2)
    except Exception:
        road_km = None
    if road_km is None or road_km < straight:
        road_km = round(straight * 1.35, 2)
    if len(_ROAD_DIST_CACHE) > 2000:
        _ROAD_DIST_CACHE.clear()
    _ROAD_DIST_CACHE[key] = road_km
    return road_km


def _srv():
    """Late import to avoid circular import with server.py."""
    import server
    return server


def _utc_now() -> datetime.datetime:
    return datetime.datetime.now(datetime.timezone.utc)


def _now_iso() -> str:
    return _utc_now().isoformat()


def _safe_optional_query(cursor, sql: str, params=()):
    """Run an optional-table SELECT safely without aborting a PostgreSQL transaction."""
    s = _srv()
    use_sp = getattr(s, 'PH', '?') == '%s' and hasattr(cursor, 'connection')
    if use_sp:
        cursor.execute('SAVEPOINT opt_q')
    try:
        cursor.execute(sql, params)
        rows = cursor.fetchall()
        if use_sp:
            cursor.execute('RELEASE SAVEPOINT opt_q')
        return rows
    except Exception:
        if use_sp:
            try:
                cursor.execute('ROLLBACK TO SAVEPOINT opt_q')
            except Exception:
                pass
        return []


def _skill_matches_verified(required_slug: str, verified_slugs: set) -> bool:
    req = normalize_skill_slug(required_slug)
    if req in verified_slugs:
        return True
    aliases = SKILL_ALIASES.get(req, set())
    return any(normalize_skill_slug(a) in verified_slugs for a in aliases)


def _parse_dt_utc(val):
    if not val:
        return None
    if isinstance(val, datetime.datetime):
        return val if val.tzinfo else val.replace(tzinfo=datetime.timezone.utc)
    try:
        dt = datetime.datetime.fromisoformat(str(val).replace('Z', '+00:00'))
        return dt if dt.tzinfo else dt.replace(tzinfo=datetime.timezone.utc)
    except Exception:
        return None


def enforce_partner_verification_24h_timeout(user_id=None):
    """Auto-reject pending Partner verification requests older than 24 hours without admin action."""
    s = _srv()
    PH = s.PH
    now = datetime.datetime.now(datetime.timezone.utc)
    cutoff = now - datetime.timedelta(hours=24)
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
                            tr_d = s.dict_from_row(tr) if tr else None
                            if tr_d and tr_d.get('created_at'):
                                sub_dt = _parse_dt_utc(tr_d['created_at'])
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
                        f'''INSERT INTO notifications (user_id, notification_type, title, message, status, created_at)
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
        raw_u = cursor.fetchone()
        if not raw_u:
            return True
        u_row = s.dict_from_row(raw_u) or {}
        if str(u_row.get('partner_onboarding_status') or '').lower() == 'verified':
            return False

        sp_idx = 0

        def _safe_clean(sql, params=()):
            nonlocal sp_idx
            sp_idx += 1
            sp = f'sp_pclean_{sp_idx}'
            try:
                cursor.execute(f'SAVEPOINT {sp}')
                cursor.execute(sql, params)
                res_row = cursor.fetchone() if cursor.description else None
                cursor.execute(f'RELEASE SAVEPOINT {sp}')
                return res_row
            except Exception:
                try:
                    cursor.execute(f'ROLLBACK TO SAVEPOINT {sp}')
                except Exception:
                    pass
                return None

        # Clean up store products, store records & onboarding workspace cases for unverified partner
        _safe_clean(
            f"DELETE FROM store_products WHERE store_id IN (SELECT id FROM partner_stores WHERE CAST(owner_partner_id AS VARCHAR) = {PH} AND is_verified = FALSE)",
            (uid,),
        )
        _safe_clean(
            f"DELETE FROM partner_stores WHERE CAST(owner_partner_id AS VARCHAR) = {PH} AND is_verified = FALSE",
            (uid,),
        )
        for tbl, col in [
            ('onboarding_case_history', None),
            ('onboarding_verification_reports', None),
            ('onboarding_appointments', None),
            ('onboarding_case_assignments', None),
            ('onboarding_document_verifications', None),
            ('onboarding_verification_evidence', None),
            ('onboarding_correction_requests', None),
            ('onboarding_physical_verifications', None),
            ('onboarding_notifications', None),
            ('onboarding_cases', 'partner_user_id'),
            ('partner_vehicles', 'partner_id'),
            ('vehicle_verification_requests', 'user_id'),
            ('physical_onboarding_requests', 'user_id'),
            ('partner_skill_verifications', 'partner_id'),
        ]:
            if col is None:
                _safe_clean(
                    f"DELETE FROM {tbl} WHERE case_id IN (SELECT id FROM onboarding_cases WHERE CAST(partner_user_id AS VARCHAR) = {PH})",
                    (uid,),
                )
            else:
                _safe_clean(f"DELETE FROM {tbl} WHERE CAST({col} AS VARCHAR) = {PH}", (uid,))

        # Check if user has an independent active Poster profile / posted tasks
        has_poster = bool(
            _safe_clean(f"SELECT 1 FROM poster_profiles WHERE CAST(user_id AS VARCHAR) = {PH} LIMIT 1", (uid,))
            or _safe_clean(f"SELECT 1 FROM tasks WHERE CAST(posted_by AS VARCHAR) = {PH} LIMIT 1", (uid,))
        )

        if has_poster:
            cursor.execute(
                f'''UPDATE users
                    SET partner_category = NULL,
                        partner_subcategory = NULL,
                        partner_onboarding_status = 'none',
                        partner_onboarding_notes = NULL,
                        partner_onboarding_submitted_at = NULL,
                        partner_address = NULL,
                        partner_pincode = NULL,
                        partner_live_photo = NULL,
                        physical_verification_status = 'none',
                        physical_verification_rejected_at = NULL,
                        physical_verification_reject_reason = NULL,
                        vehicle_verification_status = 'none',
                        vehicle_verification_rejected_at = NULL,
                        vehicle_verification_reject_reason = NULL,
                        kyc_status = CASE WHEN kyc_status IN ('approved', 'verified') THEN kyc_status ELSE 'none' END,
                        kyc_rejected_at = CASE WHEN kyc_status IN ('approved', 'verified') THEN kyc_rejected_at ELSE NULL END,
                        kyc_flag_reason = CASE WHEN kyc_status IN ('approved', 'verified') THEN kyc_flag_reason ELSE NULL END,
                        partner_session_token = NULL
                    WHERE id = {PH}''',
                (uid,),
            )
            _safe_clean(f"DELETE FROM partner_profiles WHERE CAST(user_id AS VARCHAR) = {PH}", (uid,))
            _safe_clean(f"DELETE FROM wallets WHERE CAST(user_id AS VARCHAR) = {PH} AND wallet_role IN ('partner', 'store')", (uid,))
        else:
            s._purge_user_records(cursor, uid)
            deleted_user = True
        conn.commit()
    return deleted_user


def partner_can_accept_category(cursor, partner_id: str, task_category: str, task_title: str = '', task_desc: str = ''):
    """Enforce partner onboarding category, vehicle-based, and per-skill physical verification gating.
    Returns (allowed: bool, message: str, error_code: str | None).
    """
    s = _srv()
    PH = s.PH
    cat = resolve_canonical_task_category(task_category, task_title, task_desc)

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
    veh_status = (u.get('vehicle_verification_status') or 'none').lower()
    is_veh_verified = veh_status == 'verified' or (p_cat == 'delivery' and onb_status == 'verified')

    if (p_cat == 'store' and p_sub == 'garage') or (
        p_cat == 'repair' and p_sub in ('garage', 'vehicle', 'auto_repair')
    ):
        if cat == 'vehicle':
            if onb_status in ('pending', 'rejected'):
                return (
                    False,
                    'Your Partner verification is still under review (takes up to 24 hours). You can explore the app, but cannot accept tasks yet.',
                    'ONBOARDING_PENDING',
                )
            _ensure_garage_vehicle_types_column(cursor, cursor.connection)
            cursor.execute(
                f"SELECT garage_vehicle_types FROM partner_stores WHERE owner_partner_id = {PH} AND LOWER(category) IN ('garage', 'vehicle', 'auto_repair') LIMIT 1",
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
        if p_cat == 'store':
            return False, 'Store Partners manage store orders and cannot accept delivery or service tasks.', 'STORE_PARTNER_ONLY'
    elif p_cat == 'store':
        return False, 'Store Partners manage store orders and cannot accept delivery or service tasks.', 'STORE_PARTNER_ONLY'

    kyc_status = (u.get('kyc_status') or 'none').lower()
    is_kyc_or_veh_verified = kyc_status in ('approved', 'verified') or (
        cat in VEHICLE_CATEGORIES_SET and is_veh_verified
    )
    if not is_kyc_or_veh_verified:
        return False, 'Verification pending or KYC required before accepting tasks.', 'NEEDS_KYC'

    # If partner went through the new onboarding flow and is still pending/rejected
    if p_cat and onb_status in ('pending', 'rejected') and not (
        cat in VEHICLE_CATEGORIES_SET and is_veh_verified
    ):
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
            raw_vc = s.dict_from_row(r).get('vehicle_category', '')
            vc = normalize_vehicle_category(raw_vc)
            unlocked.update(VEHICLE_CATEGORY_MAP.get(vc, set()))

        # Fallback: partners verified via Admin legacy vehicle queue or users.vehicle_verification_status
        if not unlocked and is_veh_verified:
            verified_types = []
            for v_tbl, col in (('vehicle_verification_requests', 'skills'), ('vehicle_verifications', 'vehicle_type')):
                for vr in _safe_optional_query(
                    cursor,
                    f"SELECT {col} FROM {v_tbl} WHERE CAST(user_id AS VARCHAR) = {PH} AND status IN ('verified', 'approved')",
                    (str(partner_id),),
                ):
                    val = s.dict_from_row(vr).get(col)
                    if val:
                        verified_types.append(str(val))
            if not verified_types and u.get('partner_subcategory'):
                verified_types.append(str(u.get('partner_subcategory')))
            if not verified_types:
                verified_types.append('bike')
            for vt in verified_types:
                vc = normalize_vehicle_category(vt)
                unlocked.update(VEHICLE_CATEGORY_MAP.get(vc, set()))
                vt_l = vt.lower()
                if any(k in vt_l for k in ('driv', 'car', 'taxi', 'cab')):
                    unlocked.update(VEHICLE_CATEGORY_MAP['car'])
                if any(k in vt_l for k in ('mov', 'pack', 'tempo', 'auto', 'rickshaw', 'commercial')):
                    unlocked.update(VEHICLE_CATEGORY_MAP['auto'])
                if any(k in vt_l for k in ('tempo', 'truck', 'commercial')):
                    unlocked.update(VEHICLE_CATEGORY_MAP['tempo'])

        # Also allow Home Partner who specifically verified 'grocery' skill for grocery tasks
        if p_cat == 'home' and p_sub == 'grocery' and cat in ('grocery', 'groceries'):
            phys_status = (u.get('physical_verification_status') or 'none').lower()
            if phys_status == 'verified':
                return True, 'OK', None
        if cat not in unlocked:
            return (
                False,
                f'Verified vehicle required for "{task_category}". Bike/Scooty/Auto/Car unlocks Delivery, Grocery & Shopping.',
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
            f'''SELECT email, partner_category, partner_onboarding_status,
                       aadhaar_number, pan_number, phone
                FROM users WHERE id = {PH}''',
            (str(request.user_id),),
        )
        u_id_row = s.dict_from_row(cursor.fetchone()) or {}
        cur_cat = str(u_id_row.get('partner_category') or '').strip().lower()
        cur_st = str(u_id_row.get('partner_onboarding_status') or 'none').strip().lower()
        if cur_cat == p_cat and cur_st in ('verified', 'approved', 'pending'):
            return jsonify({
                'success': False,
                'existingAccount': True,
                'partnerCategory': p_cat,
                'message': f'You already have an active {p_cat.title()} Partner account on this email.',
            }), 409
        if p_cat == 'store':
            cursor.execute(
                f"SELECT id, is_verified, reject_reason FROM partner_stores WHERE CAST(owner_partner_id AS VARCHAR) = {PH} ORDER BY id DESC LIMIT 1",
                (str(request.user_id),),
            )
            ex_st = cursor.fetchone()
            if ex_st:
                ex_st_d = s.dict_from_row(ex_st)
                if ex_st_d.get('is_verified') or not (ex_st_d.get('reject_reason') or '').strip():
                    return jsonify({
                        'success': False,
                        'existingAccount': True,
                        'partnerCategory': 'store',
                        'message': 'You already have a Store Partner account on this email.',
                    }), 409
        ok_dup, dup_msg = s._check_identity_duplicates(
            cursor,
            str(request.user_id),
            aadhaar_number=u_id_row.get('aadhaar_number') or '',
            pan_number=u_id_row.get('pan_number') or '',
            email=u_id_row.get('email') or '',
            app_type='partner',
            target_category=p_cat,
            check_phone=False,
        )
        if not ok_dup:
            return jsonify({'success': False, 'existingAccount': True, 'message': dup_msg}), 409
        cursor.execute(
            f'''
            UPDATE users
            SET partner_category = {PH},
                partner_subcategory = {PH},
                partner_onboarding_status = CASE WHEN COALESCE(partner_onboarding_status, 'none') = 'verified' THEN 'verified' ELSE 'none' END,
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

    norm_onb = s._normalize_partner_onboarding_status(u, app_type='partner')
    return jsonify({
        'success': True,
        'partnerCategory': u.get('partner_category'),
        'partnerSubcategory': u.get('partner_subcategory'),
        'onboardingStatus': norm_onb,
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
    govt_id_type = (data.get('govtIdType') or 'Aadhaar & PAN').strip()
    aadhaar_num = (data.get('aadhaarNumber') or (data.get('govtIdNumber') if 'aadhaar' in govt_id_type.lower() else '') or '').strip().upper()
    pan_num = (data.get('panNumber') or (data.get('govtIdNumber') if 'pan' in govt_id_type.lower() else '') or '').strip().upper()
    aadhaar_front = data.get('aadhaarFrontImage') or (data.get('docFrontImage') if 'aadhaar' in govt_id_type.lower() else None)
    aadhaar_back = data.get('aadhaarBackImage') or (data.get('docBackImage') if 'aadhaar' in govt_id_type.lower() else None)
    pan_front = data.get('panFrontImage') or (data.get('docFrontImage') if 'pan' in govt_id_type.lower() else None)
    doc_front = aadhaar_front or data.get('docFrontImage')
    doc_back = aadhaar_back or data.get('docBackImage')
    live_photo = data.get('livePhoto')
    notes = (data.get('notes') or '').strip()

    if 'voter' in govt_id_type.lower():
        return jsonify({'success': False, 'message': 'Voter ID is removed. Both Aadhaar Card and PAN Card are mandatory for Partner onboarding.'}), 400

    if not name or not phone or not address or not service_type:
        return jsonify({'success': False, 'message': 'Name, mobile number, address, and service type are required.'}), 400
    if not aadhaar_num or not pan_num:
        return jsonify({'success': False, 'message': 'Both Aadhaar Card number and PAN Card number are mandatory for Partner onboarding.'}), 400
    if not aadhaar_front or not aadhaar_back:
        return jsonify({'success': False, 'message': 'Please upload both Front and Back images of your Aadhaar Card.'}), 400
    if not pan_front:
        return jsonify({'success': False, 'message': 'Please upload the Front image of your PAN Card.'}), 400

    fmt_ok_a, aadhaar_num, fmt_err_a = s._validate_gov_id_format('aadhaar', aadhaar_num)
    if not fmt_ok_a:
        return jsonify({'success': False, 'message': fmt_err_a}), 400
    fmt_ok_p, pan_num, fmt_err_p = s._validate_gov_id_format('pan', pan_num)
    if not fmt_ok_p:
        return jsonify({'success': False, 'message': fmt_err_p}), 400

    govt_id_type = 'Aadhaar + PAN'
    govt_id_number = f'AADHAAR:{aadhaar_num} | PAN:{pan_num}'

    if alt_phone and alt_phone == phone:
        return jsonify({'success': False, 'message': 'Alternative mobile number must be different from primary mobile number.'}), 400

    scan_a = s._scan_and_verify_document_image(aadhaar_front, 'aadhaar', aadhaar_num)
    if not scan_a['ok']:
        return jsonify({'success': False, 'message': scan_a['note'], 'ocrStatus': scan_a['ocrStatus']}), 400
    scan_p = s._scan_and_verify_document_image(pan_front, 'pan', pan_num)
    if not scan_p['ok']:
        return jsonify({'success': False, 'message': scan_p['note'], 'ocrStatus': scan_p['ocrStatus']}), 400
    ocr_notes = [x for x in (scan_a.get('note'), scan_p.get('note')) if x]
    scan_res = {
        'ocrStatus': scan_a.get('ocrStatus') or scan_p.get('ocrStatus') or 'checked',
        'detectedType': 'aadhaar+pan',
        'detectedNumber': f"{scan_a.get('detectedNumber') or ''}|{scan_p.get('detectedNumber') or ''}".strip('|'),
        'note': ' ; '.join(ocr_notes),
    }

    full_address = f'{address}, PIN {pincode}' if pincode and pincode not in address else address
    now_dt = datetime.datetime.now(datetime.timezone.utc)
    now = now_dt.isoformat()

    with s.get_db() as (cursor, conn):
        ok_dup, dup_msg = s._check_identity_duplicates(
            cursor, uid, phone=phone, aadhaar_number=aadhaar_num, pan_number=pan_num,
            app_type='partner', target_category=p_cat,
        )
        if not ok_dup:
            return jsonify({'success': False, 'message': dup_msg}), 409

        cursor.execute(
            f'''
            INSERT INTO physical_onboarding_requests
                (user_id, user_name, address, primary_phone, alternative_phone, skills,
                 govt_id_type, govt_id_number, preferred_slot, notes, status,
                 live_photo, email, pincode, doc_front_image, doc_back_image,
                 aadhaar_number, aadhaar_front_image, aadhaar_back_image,
                 pan_number, pan_front_image, partner_category,
                 ocr_status, ocr_detected_type, ocr_detected_number, ocr_flag_reason, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'Flexible / In-person', {PH}, 'pending',
                    {PH}, {PH}, {PH}, {PH}, {PH},
                    {PH}, {PH}, {PH},
                    {PH}, {PH}, {PH},
                    {PH}, {PH}, {PH}, {PH}, {PH})
            RETURNING id
            ''',
            (uid, name, full_address, phone, (alt_phone or None), service_type,
             govt_id_type, govt_id_number, notes, live_photo, email, pincode, doc_front, doc_back,
             aadhaar_num, aadhaar_front, aadhaar_back,
             pan_num, pan_front, p_cat,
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

        # Also update user profile + KYC doc snapshot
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
                    kyc_document_type = 'aadhaar',
                    kyc_document_number = COALESCE(NULLIF({PH}, ''), kyc_document_number),
                    kyc_document_image = COALESCE({PH}, kyc_document_image),
                    kyc_document_image_back = COALESCE({PH}, kyc_document_image_back),
                    kyc_live_selfie = COALESCE({PH}, kyc_live_selfie),
                    aadhaar_number = COALESCE(NULLIF({PH}, ''), aadhaar_number),
                    aadhaar_front_image = COALESCE({PH}, aadhaar_front_image),
                    aadhaar_back_image = COALESCE({PH}, aadhaar_back_image),
                    pan_number = COALESCE(NULLIF({PH}, ''), pan_number),
                    pan_front_image = COALESCE({PH}, pan_front_image),
                    kyc_status = CASE WHEN kyc_status IN ('approved', 'verified') THEN kyc_status ELSE 'pending' END
                WHERE id = {PH}''',
            (name, phone, p_cat, service_slug, now, full_address, pincode, live_photo,
             aadhaar_num, aadhaar_front, aadhaar_back, live_photo,
             aadhaar_num, aadhaar_front, aadhaar_back, pan_num, pan_front, uid),
        )
        conn.commit()

    try:
        from onboarding_api import sync_partner_onboarding_case
        sync_partner_onboarding_case(uid, source_type='home_repair', source_id=req_id, priority='HIGH')
    except Exception as _sync_err:
        print(f'[OnboardingSync] home_repair sync warning: {_sync_err}')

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
    aadhaar_num = (data.get('aadhaarNumber') or '').strip().upper()
    pan_num = (data.get('panNumber') or '').strip().upper()
    aadhaar_front = data.get('aadhaarFrontImage')
    aadhaar_back = data.get('aadhaarBackImage')
    pan_front = data.get('panFrontImage')

    if not dl_number or not rc_number:
        return jsonify({'success': False, 'message': 'Driving License number and Vehicle RC number are required.'}), 400

    if aadhaar_num:
        ok_a, aadhaar_num, err_a = s._validate_gov_id_format('aadhaar', aadhaar_num)
        if not ok_a:
            return jsonify({'success': False, 'message': err_a}), 400
    if pan_num:
        ok_p, pan_num, err_p = s._validate_gov_id_format('pan', pan_num)
        if not ok_p:
            return jsonify({'success': False, 'message': err_p}), 400
    if aadhaar_front and aadhaar_num:
        s_a = s._scan_and_verify_document_image(aadhaar_front, 'aadhaar', aadhaar_num)
        if not s_a['ok']:
            return jsonify({'success': False, 'message': s_a['note'], 'ocrStatus': s_a['ocrStatus']}), 400
    if pan_front and pan_num:
        s_p = s._scan_and_verify_document_image(pan_front, 'pan', pan_num)
        if not s_p['ok']:
            return jsonify({'success': False, 'message': s_p['note'], 'ocrStatus': s_p['ocrStatus']}), 400

    v_cat = normalize_vehicle_category(vehicle_type)
    now = _now_iso()
    uid = str(request.user_id)
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'SELECT kyc_status, aadhaar_number, pan_number FROM users WHERE id = {PH}',
            (uid,),
        )
        urow = s.dict_from_row(cursor.fetchone()) or {}
        has_kyc_already = (urow.get('kyc_status') or '').lower() in ('verified', 'approved', 'pending')
        next_onb_status = 'pending' if (has_kyc_already or (aadhaar_num and pan_num)) else 'none'
        ok_dup, dup_msg = s._check_identity_duplicates(
            cursor, uid, phone=phone, aadhaar_number=aadhaar_num, pan_number=pan_num,
            app_type='partner', target_category='delivery',
        )
        if not ok_dup:
            return jsonify({'success': False, 'message': dup_msg}), 409
        cursor.execute(
            f'''
            INSERT INTO partner_vehicles
                (partner_id, vehicle_type, vehicle_category, dl_number, rc_number, dl_image, rc_image,
                 full_name, phone, email, address, live_photo, vehicle_reg_number, dl_expiry, rc_expiry,
                 insurance_number, insurance_expiry, insurance_image, puc_number, puc_expiry, puc_image,
                 permit_number, permit_image, fitness_number, fitness_image, location_consent,
                 aadhaar_number, aadhaar_front_image, aadhaar_back_image, pan_number, pan_front_image,
                 notes, status, created_at, updated_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                    {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                    {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                    {PH}, {PH}, {PH}, {PH}, {PH},
                    {PH}, {PH}, {PH}, {PH}, {PH},
                    {PH}, 'pending', {PH}, {PH})
            RETURNING id
            ''',
            (uid, vehicle_type, v_cat, dl_number, rc_number, dl_image, rc_image,
             full_name, phone, email, address, live_photo, vehicle_reg, dl_expiry, rc_expiry,
             insurance_number, insurance_expiry, insurance_image, puc_number, puc_expiry, puc_image,
             permit_number, permit_image, fitness_number, fitness_image, loc_consent,
             aadhaar_num or None, aadhaar_front, aadhaar_back, pan_num or None, pan_front,
             notes, now, now),
        )
        req_id = s.dict_from_row(cursor.fetchone())['id']

        # Also mirror into vehicle_verification_requests for WorkmateAdmin compatibility
        # Use SAVEPOINT in PostgreSQL so any mirror error never aborts the main transaction.
        try:
            if PH == '%s':
                cursor.execute('SAVEPOINT sp_vvr')
            cursor.execute(
                f'''
                INSERT INTO vehicle_verification_requests
                    (user_id, user_name, address, primary_phone, alternative_phone, skills,
                     vehicle_type, dl_number, rc_number, dl_image, rc_image, notes, status, created_at, updated_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'pending', NOW(), NOW())
                ''',
                (uid, full_name or 'Partner', address or 'India', phone or '', '', vehicle_type or 'delivery',
                 vehicle_type, dl_number, rc_number,
                 dl_image, rc_image, f'Ins:{insurance_number} PUC:{puc_number} {notes}'.strip()),
            )
            if PH == '%s':
                cursor.execute('RELEASE SAVEPOINT sp_vvr')
        except Exception as _vvr_err:
            print(f'[VehicleSubmit] vehicle_verification_requests mirror note: {_vvr_err}')
            if PH == '%s':
                try:
                    cursor.execute('ROLLBACK TO SAVEPOINT sp_vvr')
                except Exception:
                    pass

        next_kyc_status = 'pending' if (has_kyc_already or (aadhaar_num and pan_num)) else (urow.get('kyc_status') or 'none')
        cursor.execute(
            f'''UPDATE users
                SET vehicle_verification_status = 'pending',
                    partner_category = 'delivery',
                    partner_subcategory = {PH},
                    partner_onboarding_status = CASE WHEN COALESCE(partner_onboarding_status, 'none') = 'verified' THEN 'verified' ELSE {PH} END,
                    partner_onboarding_submitted_at = {PH},
                    partner_onboarding_notes = NULL,
                    location_tracking_consent = CASE WHEN {PH} THEN TRUE ELSE COALESCE(location_tracking_consent, FALSE) END,
                    partner_address = COALESCE(NULLIF({PH}, ''), partner_address),
                    partner_live_photo = COALESCE({PH}, partner_live_photo),
                    aadhaar_number = COALESCE(NULLIF({PH}, ''), aadhaar_number),
                    aadhaar_front_image = COALESCE({PH}, aadhaar_front_image),
                    aadhaar_back_image = COALESCE({PH}, aadhaar_back_image),
                    pan_number = COALESCE(NULLIF({PH}, ''), pan_number),
                    pan_front_image = COALESCE({PH}, pan_front_image),
                    kyc_live_selfie = COALESCE({PH}, kyc_live_selfie),
                    kyc_status = CASE WHEN kyc_status IN ('approved', 'verified') THEN kyc_status ELSE {PH} END
                WHERE id = {PH}''',
            (v_cat, next_onb_status, now, loc_consent, address, live_photo,
             aadhaar_num, aadhaar_front, aadhaar_back, pan_num, pan_front, live_photo, next_kyc_status, uid),
        )
        conn.commit()

    try:
        from onboarding_api import sync_partner_onboarding_case
        sync_partner_onboarding_case(uid, source_type='vehicle', source_id=req_id, priority='HIGH')
    except Exception as _sync_err:
        print(f'[OnboardingSync] vehicle sync warning: {_sync_err}')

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
            f'''UPDATE users
                SET vehicle_verification_status = {PH},
                    partner_onboarding_status = {PH},
                    partner_onboarding_notes = {PH},
                    partner_category = CASE WHEN {PH} = 'verified' THEN COALESCE(NULLIF(partner_category, ''), 'delivery') ELSE partner_category END,
                    kyc_status = CASE WHEN {PH} = 'verified' AND LOWER(COALESCE(kyc_status, 'none')) NOT IN ('approved', 'verified') THEN 'verified' ELSE kyc_status END
                WHERE id = {PH}''',
            (new_status, new_status, None if new_status == 'verified' else reason, new_status, new_status, partner_id),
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

    try:
        from onboarding_api import sync_partner_onboarding_case
        sync_partner_onboarding_case(request.user_id, source_type='skill', priority='NORMAL')
    except Exception as _sync_err:
        print(f'[OnboardingSync] skill sync warning: {_sync_err}')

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
    now_dt = _utc_now()
    lat = request.args.get('lat', type=float)
    lng = request.args.get('lng', type=float)
    radius_km = request.args.get('radius', 30.0, type=float)

    eligible_tasks = []
    try:
        with s.get_db() as (cursor, _):
            try:
                cursor.execute(
                    f'''
                    SELECT t.*, u.name AS poster_name, u.rating AS poster_rating,
                           ps.store_name, ps.address AS store_address, ps.lat AS store_lat, ps.lng AS store_lng,
                           so.id AS store_order_id, so.items_json, so.items_total, so.status AS store_order_status
                    FROM tasks t
                    LEFT JOIN users u ON u.id = t.posted_by
                    LEFT JOIN partner_stores ps ON ps.id = t.store_id
                    LEFT JOIN store_orders so ON so.task_id = t.id
                    WHERE t.status IN ('active', 'open', 'posted')
                      AND t.posted_by != {PH}
                    ORDER BY t.posted_at DESC
                    LIMIT 100
                    ''',
                    (str(request.user_id),),
                )
            except Exception as join_err:
                print(f'[/api/partner/tasks] Full join fallback: {join_err}')
                try:
                    cursor.connection.rollback()
                except Exception:
                    pass
                cursor.execute(
                    f'''
                    SELECT t.*, COALESCE(u.name, 'Anonymous') AS poster_name,
                           COALESCE(u.rating, 5.0) AS poster_rating
                    FROM tasks t
                    LEFT JOIN users u ON u.id = t.posted_by
                    WHERE t.status IN ('active', 'open', 'posted')
                      AND t.posted_by != {PH}
                    ORDER BY t.posted_at DESC
                    LIMIT 100
                    ''',
                    (str(request.user_id),),
                )
            rows = [s.dict_from_row(r) for r in cursor.fetchall()]

            for task in rows:
                exp_dt = _parse_dt_utc(task.get('expires_at'))
                if exp_dt is not None and exp_dt <= now_dt:
                    continue
                # Store delivery orders are only visible to delivery partners AFTER store accepts
                if task.get('order_type') == 'store_delivery' and task.get('store_order_status') not in ('accepted_packing', 'packed'):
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
                t_lat = task.get('location_lat') or task.get('store_lat')
                t_lng = task.get('location_lng') or task.get('store_lng')
                if lat is not None and lng is not None and t_lat and t_lng:
                    dist = haversine_km(lat, lng, float(t_lat), float(t_lng))
                    if dist > radius_km:
                        continue
                    task['distanceKm'] = round(dist, 2)
                for num_k in ('price', 'service_charge', 'location_lat', 'location_lng',
                              'drop_location_lat', 'drop_location_lng', 'poster_rating',
                              'store_lat', 'store_lng', 'items_total'):
                    if task.get(num_k) is not None:
                        try:
                            task[num_k] = float(task[num_k])
                        except Exception:
                            pass
                eligible_tasks.append(task)
            if eligible_tasks:
                _app_meta = s._get_applicants_meta(
                    cursor,
                    [t.get('id') for t in eligible_tasks if t.get('id') is not None],
                    request.user_id,
                )
                for _et in eligible_tasks:
                    _cnt, _ha = _app_meta.get(str(_et.get('id')), (0, False))
                    _et['applicants_count'] = _cnt
                    _et['has_applied'] = _ha
    except Exception as e:
        import traceback
        print(f'[/api/partner/tasks] Error: {e}')
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Failed to load partner tasks: {e}', 'tasks': []}), 500

    eligible_tasks.sort(key=lambda t: float(t.get('distanceKm')) if t.get('distanceKm') is not None else 999999.0)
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

    if not store_name or not address or lat is None or lng is None:
        return jsonify({'success': False, 'message': 'storeName, address, lat, and lng are required.'}), 400
    if gst_enabled and (not gst_number or len(gst_number) < 15):
        return jsonify({'success': False, 'message': 'Valid 15-character GSTIN is required when GST is enabled.'}), 400

    full_address = f'{address}, PIN {pincode}' if pincode and pincode not in address else address
    now = _now_iso()
    uid = str(request.user_id)
    aadhaar_num = (data.get('aadhaarNumber') or '').strip().upper()
    pan_num = (data.get('panNumber') or '').strip().upper()
    aadhaar_front = data.get('aadhaarFrontImage')
    aadhaar_back = data.get('aadhaarBackImage')
    pan_front = data.get('panFrontImage')
    if aadhaar_num:
        ok_a, aadhaar_num, err_a = s._validate_gov_id_format('aadhaar', aadhaar_num)
        if not ok_a:
            return jsonify({'success': False, 'message': err_a}), 400
        if aadhaar_front:
            sa = s._scan_and_verify_document_image(aadhaar_front, 'aadhaar', aadhaar_num)
            if not sa['ok']:
                return jsonify({'success': False, 'message': sa['note'], 'ocrStatus': sa['ocrStatus']}), 400
    if pan_num:
        ok_p, pan_num, err_p = s._validate_gov_id_format('pan', pan_num)
        if not ok_p:
            return jsonify({'success': False, 'message': err_p}), 400
        if pan_front:
            sp = s._scan_and_verify_document_image(pan_front, 'pan', pan_num)
            if not sp['ok']:
                return jsonify({'success': False, 'message': sp['note'], 'ocrStatus': sp['ocrStatus']}), 400

    with s.get_db() as (cursor, conn):
        cursor.execute(f'SELECT email FROM users WHERE id = {PH}', (uid,))
        u_mail_row = s.dict_from_row(cursor.fetchone()) or {}
        owner_email = (u_mail_row.get('email') or '').strip().lower()
        cursor.execute(
            f"SELECT id, is_verified, reject_reason FROM partner_stores WHERE CAST(owner_partner_id AS VARCHAR) = {PH} ORDER BY id DESC LIMIT 1",
            (uid,),
        )
        existing_own_store = cursor.fetchone()
        if existing_own_store:
            ex_d = s.dict_from_row(existing_own_store)
            if ex_d.get('is_verified') or not (ex_d.get('reject_reason') or '').strip():
                return jsonify({
                    'success': False,
                    'existingAccount': True,
                    'message': 'A Store Partner account already exists on this email. Please use your existing store account.',
                }), 409
        ok_dup, dup_msg = s._check_identity_duplicates(
            cursor, uid, aadhaar_number=aadhaar_num, pan_number=pan_num,
            email=owner_email,
            app_type='partner', target_category='store', check_phone=False,
        )
        if not ok_dup:
            return jsonify({'success': False, 'existingAccount': True, 'message': dup_msg}), 409
        _ensure_store_subscription_schema(cursor, conn)
        _now_dt = datetime.datetime.now(datetime.timezone.utc)
        _trial_end_iso = (_now_dt + datetime.timedelta(days=STORE_TRIAL_DAYS)).isoformat()
        _grace_end_iso = (_now_dt + datetime.timedelta(days=STORE_TRIAL_DAYS + STORE_GRACE_DAYS)).isoformat()
        cursor.execute(
            f'''
            INSERT INTO partner_stores
                (owner_partner_id, owner_name, store_name, category, address, pincode, lat, lng,
                 open_time, close_time, kyc_doc_url, gst_enabled, gst_number, gst_rate,
                 store_owner_photo, is_verified, is_open,
                 trial_started_at, trial_ends_at, grace_ends_at,
                 subscription_plan, subscription_status,
                 created_at, updated_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                    {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                    {PH}, FALSE, TRUE,
                    {PH}, {PH}, {PH},
                    'trial', 'trial',
                    {PH}, {PH})
            RETURNING *
            ''',
            (uid, owner_name or None, store_name, category, full_address, pincode or None,
             float(lat), float(lng), open_time, close_time, kyc_doc_url,
             gst_enabled, gst_number, gst_rate, store_owner_photo,
             now, _trial_end_iso, _grace_end_iso, now, now),
        )
        store = s.dict_from_row(cursor.fetchone())
        store_id = store['id']

        saved_products = []
        for p in products:
            p_name = (p.get('name') or '').strip()
            p_unit = (p.get('unit') or '1 pc').strip()
            p_price = float(p.get('price') or 0)
            p_master_id = p.get('masterProductId')
            if not p_name or p_price <= 0:
                continue
            cursor.execute(
                f'''INSERT INTO store_products
                    (store_id, master_product_id, name, category, unit, price, in_stock, created_at, updated_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, TRUE, {PH}, {PH})
                    RETURNING *''',
                (store_id, p_master_id, p_name, category, p_unit, p_price, now, now),
            )
            saved_products.append(s.dict_from_row(cursor.fetchone()))

        cursor.execute(
            f'''UPDATE users
                SET partner_category = 'store',
                    partner_subcategory = {PH},
                    partner_onboarding_status = CASE
                        WHEN LOWER(COALESCE(kyc_status, 'none')) IN ('pending', 'verified', 'approved')
                        THEN 'pending'
                        ELSE COALESCE(NULLIF(partner_onboarding_status, ''), 'none')
                    END,
                    partner_onboarding_submitted_at = CASE
                        WHEN LOWER(COALESCE(kyc_status, 'none')) IN ('pending', 'verified', 'approved')
                        THEN {PH}
                        ELSE partner_onboarding_submitted_at
                    END,
                    partner_onboarding_notes = NULL,
                    partner_address = COALESCE(NULLIF({PH}, ''), partner_address),
                    partner_pincode = COALESCE(NULLIF({PH}, ''), partner_pincode),
                    partner_live_photo = COALESCE({PH}, partner_live_photo),
                    aadhaar_number = COALESCE(NULLIF({PH}, ''), aadhaar_number),
                    aadhaar_front_image = COALESCE({PH}, aadhaar_front_image),
                    aadhaar_back_image = COALESCE({PH}, aadhaar_back_image),
                    pan_number = COALESCE(NULLIF({PH}, ''), pan_number),
                    pan_front_image = COALESCE({PH}, pan_front_image)
                WHERE id = {PH}''',
            (category, now, full_address, pincode, store_owner_photo,
             aadhaar_num or None, aadhaar_front, aadhaar_back, pan_num or None, pan_front, uid),
        )
        conn.commit()

    try:
        from onboarding_api import sync_partner_onboarding_case
        sync_partner_onboarding_case(uid, source_type='store', source_id=store_id, priority='HIGH')
    except Exception as _sync_err:
        print(f'[OnboardingSync] store sync warning: {_sync_err}')

    return jsonify({'success': True, 'store': store, 'productsCount': len(saved_products)}), 201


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
        f'Your store "{store["store_name"]}" is now live! Customers within 5 km can order.'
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
        _ensure_store_subscription_schema(cursor, conn)
        cursor.execute(
            f'SELECT * FROM partner_stores WHERE owner_partner_id = {PH} ORDER BY created_at DESC',
            (str(request.user_id),),
        )
        stores = []
        for r in cursor.fetchall():
            st = _coerce_numeric_dict(
                s.dict_from_row(r),
                float_keys=('lat', 'lng', 'reliability_score', 'rating', 'gst_rate'),
                int_keys=('id', 'consecutive_accepts', 'accepted_count', 'rejected_count', 'timeout_count'),
            )
            sub = _compute_store_subscription_state(st, cursor=cursor)
            st['subscription'] = sub
            st['subscription_status'] = sub['status']
            st['subscription_plan'] = sub['plan']
            st['is_subscription_locked'] = sub['isLocked']
            stores.append(st)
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
        _ensure_store_subscription_schema(cursor, conn)
        cursor.execute(
            f'SELECT * FROM partner_stores WHERE id = {PH} AND owner_partner_id = {PH}',
            (store_id, str(request.user_id)),
        )
        cur_row = cursor.fetchone()
        if not cur_row:
            return jsonify({'success': False, 'message': 'Store not found'}), 404
        cur_store = s.dict_from_row(cur_row)
        sub = _compute_store_subscription_state(cur_store, cursor=cursor)
        if is_open and sub['isLocked']:
            return jsonify({
                'success': False,
                'subscriptionLocked': True,
                'subscription': sub,
                'message': 'Store account is locked after the 30-day free trial and 7-day grace period. Please purchase a plan to reopen.',
            }), 402
        cursor.execute(
            f'UPDATE partner_stores SET is_open = {PH}, updated_at = {PH} WHERE id = {PH} AND owner_partner_id = {PH} RETURNING *',
            (is_open, now, store_id, str(request.user_id)),
        )
        row = cursor.fetchone()
        store = s.dict_from_row(row)
        store['subscription'] = sub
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
        items = [
            _coerce_numeric_dict(
                s.dict_from_row(r),
                float_keys=('default_price',),
                int_keys=('id',),
            )
            for r in cursor.fetchall()
        ]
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
                f'SELECT * FROM store_products WHERE store_id = {PH} ORDER BY in_stock DESC, name',
                (store_id,),
            )
            products = [
                _coerce_numeric_dict(
                    s.dict_from_row(r),
                    float_keys=('price',),
                    int_keys=('id', 'store_id', 'master_product_id'),
                )
                for r in cursor.fetchall()
            ]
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
            saved.append(
                _coerce_numeric_dict(
                    s.dict_from_row(cursor.fetchone()),
                    float_keys=('price',),
                    int_keys=('id', 'store_id', 'master_product_id'),
                )
            )
        conn.commit()
    try:
        s.socketio.emit('store_catalog_updated', {'storeId': store_id}, room=f'store_{store_id}')
    except Exception:
        pass
    return jsonify({'success': True, 'products': saved}), 201


@partner_bp.route('/api/partner/stores/<int:store_id>/products/<int:product_id>', methods=['PATCH', 'DELETE'])
def manage_single_store_product(store_id, product_id):
    s = _srv()
    return s.require_auth(s.require_app('partner')(_manage_single_store_product))(store_id, product_id)


def _manage_single_store_product(store_id, product_id):
    s = _srv()
    PH = s.PH
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'SELECT id FROM partner_stores WHERE id = {PH} AND owner_partner_id = {PH}',
            (store_id, str(request.user_id)),
        )
        if not cursor.fetchone():
            return jsonify({'success': False, 'message': 'Store not owned by you'}), 403

        if request.method == 'DELETE':
            cursor.execute(
                f'DELETE FROM store_products WHERE id = {PH} AND store_id = {PH}',
                (product_id, store_id),
            )
            conn.commit()
            try:
                s.socketio.emit('store_catalog_updated', {'storeId': store_id}, room=f'store_{store_id}')
            except Exception:
                pass
            return jsonify({'success': True, 'deletedId': product_id})

        data = request.get_json(silent=True) or {}
        sets = []
        params = []
        if 'price' in data:
            try:
                pr = float(data['price'])
            except Exception:
                return jsonify({'success': False, 'message': 'Invalid price'}), 400
            if pr <= 0:
                return jsonify({'success': False, 'message': 'Price must be greater than 0'}), 400
            sets.append(f'price = {PH}')
            params.append(round(pr, 2))
        if 'inStock' in data or 'in_stock' in data:
            stock_val = bool(data.get('inStock') if 'inStock' in data else data.get('in_stock'))
            sets.append(f'in_stock = {PH}')
            params.append(stock_val)
        if 'name' in data and str(data['name']).strip():
            sets.append(f'name = {PH}')
            params.append(str(data['name']).strip())
        if 'unit' in data and str(data['unit']).strip():
            sets.append(f'unit = {PH}')
            params.append(str(data['unit']).strip())
        if not sets:
            return jsonify({'success': False, 'message': 'No fields to update'}), 400

        sets.append(f'updated_at = {PH}')
        params.append(_now_iso())
        params.extend([product_id, store_id])
        cursor.execute(
            f"UPDATE store_products SET {', '.join(sets)} WHERE id = {PH} AND store_id = {PH} RETURNING *",
            tuple(params),
        )
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Product not found'}), 404
        updated = _coerce_numeric_dict(
            s.dict_from_row(row),
            float_keys=('price',),
            int_keys=('id', 'store_id', 'master_product_id'),
        )
        conn.commit()
    try:
        s.socketio.emit('store_catalog_updated', {'storeId': store_id}, room=f'store_{store_id}')
    except Exception:
        pass
    return jsonify({'success': True, 'product': updated})


@partner_bp.route('/api/poster/stores/nearby', methods=['GET'])
def get_nearby_partner_stores():
    """Strictly return verified, open partner stores within 5.0 km, ranked by acceptance score."""
    s = _srv()
    return s.require_auth(s.require_app('poster')(_get_nearby_partner_stores))()


def _coerce_numeric_dict(row: dict, float_keys=(), int_keys=()) -> dict:
    """Ensure PostgreSQL DECIMAL/NUMERIC fields serialize as native JSON float/int, never strings."""
    for k in float_keys:
        if row.get(k) is not None:
            try:
                row[k] = float(row[k])
            except Exception:
                pass
    for k in int_keys:
        if row.get(k) is not None:
            try:
                row[k] = int(row[k])
            except Exception:
                pass
    return row


def _get_nearby_partner_stores():
    s = _srv()
    PH = s.PH
    lat = request.args.get('lat', type=float)
    lng = request.args.get('lng', type=float)
    category = normalize_skill_slug(request.args.get('category') or '')
    req_radius = request.args.get('radius', type=float)
    radius_km = min(max(req_radius if req_radius is not None else MAX_STORE_RADIUS_KM, 1.0), 15.0)
    if lat is None or lng is None:
        return jsonify({'success': False, 'message': 'Delivery lat and lng are required.'}), 400

    with s.get_db() as (cursor, conn):
        _ensure_store_subscription_schema(cursor, conn)
        sql = '''
            SELECT id, owner_partner_id, store_name, category, address, lat, lng,
                   open_time, close_time, reliability_score, consecutive_accepts,
                   accepted_count, rejected_count, rating,
                   created_at, trial_started_at, trial_ends_at, grace_ends_at,
                   subscription_plan, subscription_status, subscription_expires_at,
                   subscription_locked_at
            FROM partner_stores
            WHERE is_verified = TRUE AND is_open = TRUE
        '''
        params = []
        if category and category != 'all':
            if category in ('grocery', 'groceries'):
                sql += f" AND category IN ({PH}, {PH}, {PH}, {PH}, {PH})"
                params.extend(['grocery', 'supermarket', 'vegetable_shop', 'dairy', 'bakery'])
            elif category in ('shopping', 'shopping_and_errands', 'errands'):
                sql += f" AND category IN ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})"
                params.extend(['shopping', 'clothing', 'grocery', 'supermarket', 'bakery', 'pharmacy'])
            else:
                sql += f' AND category = {PH}'
                params.append(category)
        cursor.execute(sql, tuple(params))
        rows = [s.dict_from_row(r) for r in cursor.fetchall()]

        results = []
        for st in rows:
            sub = _compute_store_subscription_state(st)
            if sub['isLocked']:
                continue
            straight_dist = haversine_km(lat, lng, float(st['lat']), float(st['lng']))
            if straight_dist <= radius_km:
                dist = round(straight_dist * 1.25, 2)
                rel = float(st.get('reliability_score') or 80.0)
                rat = float(st.get('rating') or 4.8)
                rank_score = (rel * 0.65) + (rat * 7.0) - (dist * 3.0)
                _coerce_numeric_dict(
                    st,
                    float_keys=('lat', 'lng', 'reliability_score', 'rating'),
                    int_keys=('id', 'consecutive_accepts', 'accepted_count', 'rejected_count'),
                )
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

    return jsonify({'success': True, 'radiusKm': radius_km, 'stores': results})


@partner_bp.route('/api/poster/stores/<int:store_id>/products', methods=['GET'])
def get_store_products_for_poster(store_id):
    s = _srv()
    return s.require_auth(s.require_app('poster')(_get_store_products_for_poster))(store_id)


def _get_store_products_for_poster(store_id):
    s = _srv()
    PH = s.PH
    with s.get_db() as (cursor, _):
        cursor.execute(
            f'SELECT * FROM partner_stores WHERE id = {PH} AND is_verified = TRUE',
            (store_id,),
        )
        st = cursor.fetchone()
        if not st:
            return jsonify({'success': False, 'message': 'Verified partner store not found'}), 404
        cursor.execute(
            f'SELECT * FROM store_products WHERE store_id = {PH} ORDER BY in_stock DESC, name',
            (store_id,),
        )
        store_dict = _coerce_numeric_dict(
            s.dict_from_row(st),
            float_keys=('lat', 'lng', 'reliability_score', 'rating', 'gst_rate'),
            int_keys=('id', 'consecutive_accepts', 'accepted_count', 'rejected_count', 'timeout_count'),
        )
        products = [
            _coerce_numeric_dict(
                s.dict_from_row(r),
                float_keys=('price',),
                int_keys=('id', 'store_id', 'master_product_id'),
            )
            for r in cursor.fetchall()
        ]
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
    store = _coerce_numeric_dict(
        s.dict_from_row(st_row),
        float_keys=('lat', 'lng', 'reliability_score', 'rating', 'gst_rate'),
        int_keys=('id', 'consecutive_accepts', 'accepted_count', 'rejected_count', 'timeout_count'),
    )
    straight_km = haversine_km(float(store['lat']), float(store['lng']), float(drop_lat), float(drop_lng))
    if straight_km > MAX_STORE_RADIUS_KM:
        return None, f'Store is {straight_km:.1f} km away, outside the strict {MAX_STORE_RADIUS_KM:.0f} km radius.'
    dist_km = road_distance_km(float(store['lat']), float(store['lng']), float(drop_lat), float(drop_lng))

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
    delivery_fee = round(
        max(GROCERY_DELIVERY_FEE_MIN, GROCERY_DELIVERY_FEE_BASE + dist_km * GROCERY_DELIVERY_FEE_PER_KM),
        2,
    )
    poster_fee = GROCERY_POSTER_PLATFORM_FEE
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


def _compute_multi_store_quote(cursor, stores_req: list, drop_lat: float, drop_lng: float):
    """Compute chained multi-stop route, ₹15+₹7/km (min ₹25) route fee, ₹7/extra stop, ₹5 platform fee."""
    s = _srv()
    if not isinstance(stores_req, list) or not stores_req:
        return None, 'At least one store with items is required.'
    if len(stores_req) == 1:
        single = stores_req[0]
        q, err = _compute_quote(
            cursor,
            int(single.get('storeId') or 0),
            single.get('items') or [],
            drop_lat,
            drop_lng,
        )
        if err:
            return None, err
        st = q['store']
        route_fee = q['deliveryFee']
        rider_comm = round(route_fee * GROCERY_PARTNER_COMMISSION_RATE, 2)
        return {
            'isMultiStore': False,
            'stores': [{
                'store': st,
                'storeId': int(st['id']),
                'storeName': st['store_name'],
                'stopSequence': 1,
                'items': q['items'],
                'itemsSubtotal': q['itemsSubtotal'],
                'gstAmount': q['gstAmount'],
                'itemsAmount': q['itemsAmount'],
            }],
            'storeCount': 1,
            'totalRouteKm': q['distanceKm'],
            'routeFee': route_fee,
            'extraStopFee': 0.0,
            'deliveryFee': route_fee,
            'posterPlatformFee': q['posterPlatformFee'],
            'itemsAmount': q['itemsAmount'],
            'totalPaid': q['totalPaid'],
            'riderNetPayout': round(route_fee - rider_comm, 2),
        }, None

    # Validate each store and its items
    store_entries = []
    seen_ids = set()
    for entry in stores_req:
        sid = int(entry.get('storeId') or 0)
        if sid <= 0 or sid in seen_ids:
            continue
        seen_ids.add(sid)
        q, err = _compute_quote(cursor, sid, entry.get('items') or [], drop_lat, drop_lng)
        if err:
            return None, err
        store_entries.append(q)

    if len(store_entries) < 2:
        return None, 'Select items from at least two distinct stores for multi-store checkout.'

    anchor = store_entries[0]['store']
    a_lat, a_lng = float(anchor['lat']), float(anchor['lng'])
    for q in store_entries[1:]:
        st = q['store']
        gap_km = haversine_km(a_lat, a_lng, float(st['lat']), float(st['lng']))
        if gap_km > MULTI_STORE_CLUSTER_KM:
            return None, f'{st["store_name"]} is {gap_km:.1f} km from {anchor["store_name"]}. Multi-store orders require stores within {MULTI_STORE_CLUSTER_KM:.0f} km of each other.'

    # Order stops nearest-first starting from anchor store
    remaining = list(store_entries[1:])
    ordered = [store_entries[0]]
    cur_lat, cur_lng = a_lat, a_lng
    total_route_km = 0.0
    while remaining:
        remaining.sort(key=lambda x: haversine_km(cur_lat, cur_lng, float(x['store']['lat']), float(x['store']['lng'])))
        nxt = remaining.pop(0)
        n_lat, n_lng = float(nxt['store']['lat']), float(nxt['store']['lng'])
        total_route_km += haversine_km(cur_lat, cur_lng, n_lat, n_lng) * 1.25
        ordered.append(nxt)
        cur_lat, cur_lng = n_lat, n_lng
    total_route_km += haversine_km(cur_lat, cur_lng, float(drop_lat), float(drop_lng)) * 1.25
    total_route_km = round(total_route_km, 2)

    route_fee = round(max(MULTI_STORE_BASE_FEE, MULTI_STORE_BASE_FEE + total_route_km * MULTI_STORE_PER_KM), 2)
    extra_stop_fee = round(MULTI_STORE_EXTRA_STOP_FEE * (len(ordered) - 1), 2)
    delivery_fee = round(route_fee + extra_stop_fee, 2)
    poster_fee = MULTI_STORE_PLATFORM_FEE
    items_total = round(sum(float(x['itemsAmount']) for x in ordered), 2)
    total_paid = round(items_total + delivery_fee + poster_fee, 2)
    rider_comm = round(route_fee * GROCERY_PARTNER_COMMISSION_RATE, 2)
    rider_net = round((route_fee - rider_comm) + extra_stop_fee, 2)

    stops_out = []
    for idx, q in enumerate(ordered, start=1):
        st = q['store']
        stops_out.append({
            'store': st,
            'storeId': int(st['id']),
            'storeName': st['store_name'],
            'storeAddress': st.get('address') or '',
            'stopSequence': idx,
            'items': q['items'],
            'itemsSubtotal': q['itemsSubtotal'],
            'gstAmount': q['gstAmount'],
            'itemsAmount': q['itemsAmount'],
        })

    return {
        'isMultiStore': True,
        'stores': stops_out,
        'storeCount': len(stops_out),
        'totalRouteKm': total_route_km,
        'routeFee': route_fee,
        'extraStopFee': extra_stop_fee,
        'deliveryFee': delivery_fee,
        'posterPlatformFee': poster_fee,
        'itemsAmount': items_total,
        'totalPaid': total_paid,
        'riderNetPayout': rider_net,
    }, None


@partner_bp.route('/api/poster/multi-store/quote', methods=['POST'])
def quote_multi_store_order():
    s = _srv()
    return s.require_auth(s.require_app('poster')(_quote_multi_store_order))()


def _quote_multi_store_order():
    s = _srv()
    data = request.get_json(silent=True) or {}
    stores_req = data.get('stores') or []
    drop_lat = data.get('dropLat')
    drop_lng = data.get('dropLng')
    if not stores_req or drop_lat is None or drop_lng is None:
        return jsonify({'success': False, 'message': 'stores, dropLat, and dropLng are required.'}), 400
    with s.get_db() as (cursor, _):
        quote, err = _compute_multi_store_quote(cursor, stores_req, float(drop_lat), float(drop_lng))
    if err:
        return jsonify({'success': False, 'message': err}), 400
    return jsonify({'success': True, 'quote': quote})


@partner_bp.route('/api/poster/multi-store/create-razorpay-order', methods=['POST'])
def create_multi_store_razorpay_order():
    s = _srv()
    return s.require_auth(s.require_app('poster')(_create_multi_store_razorpay_order))()


def _create_multi_store_razorpay_order():
    s = _srv()
    data = request.get_json(silent=True) or {}
    stores_req = data.get('stores') or []
    drop_lat = data.get('dropLat')
    drop_lng = data.get('dropLng')
    if not stores_req or drop_lat is None or drop_lng is None:
        return jsonify({'success': False, 'message': 'stores, dropLat, and dropLng are required.'}), 400
    with s.get_db() as (cursor, _):
        quote, err = _compute_multi_store_quote(cursor, stores_req, float(drop_lat), float(drop_lng))
    if err:
        return jsonify({'success': False, 'message': err}), 400
    amount_paise = int(round(quote['totalPaid'] * 100))
    client, rzp_key_id = s.get_razorpay_client_and_key()
    if not client:
        return jsonify({'success': False, 'message': 'Payment gateway credentials not configured on server.'}), 503
    try:
        rzp_order = client.order.create({
            'amount': amount_paise,
            'currency': 'INR',
            'receipt': f'wm_mstore_{request.user_id}_{int(time.time())}',
            'payment_capture': 1,
            'notes': {'type': 'multi_store_order', 'userId': str(request.user_id), 'storeCount': str(quote['storeCount'])},
        })
    except Exception as rzp_err:
        return jsonify({'success': False, 'message': f'Razorpay error: {rzp_err}'}), 502
    return jsonify({
        'success': True,
        'razorpayOrderId': rzp_order['id'],
        'razorpayKeyId': rzp_key_id,
        'amountPaise': amount_paise,
        'quote': quote,
    })


@partner_bp.route('/api/poster/multi-store/checkout', methods=['POST'])
def checkout_multi_store_order():
    s = _srv()
    return s.require_auth(s.require_app('poster')(_checkout_multi_store_order))()


def _checkout_multi_store_order():
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    stores_req = data.get('stores') or []
    drop_lat = data.get('dropLat')
    drop_lng = data.get('dropLng')
    drop_address = (data.get('dropAddress') or '').strip()
    rzp_order_id = data.get('razorpayOrderId')
    rzp_payment_id = data.get('razorpayPaymentId')
    rzp_signature = data.get('razorpaySignature')
    if not stores_req or drop_lat is None or drop_lng is None or not drop_address:
        return jsonify({'success': False, 'message': 'stores, dropLat, dropLng, and dropAddress are required.'}), 400

    with s.get_db() as (cursor, conn):
        ensure_store_order_milestone_cols(cursor, conn)
        if rzp_payment_id:
            cursor.execute(
                f'SELECT task_id, total_paid FROM task_escrow WHERE razorpay_payment_id = {PH} LIMIT 1',
                (rzp_payment_id,),
            )
            ex = cursor.fetchone()
            if ex:
                ex_d = s.dict_from_row(ex)
                return jsonify({'success': True, 'taskId': ex_d['task_id'], 'escrowHeld': float(ex_d.get('total_paid') or 0)}), 200

        quote, err = _compute_multi_store_quote(cursor, stores_req, float(drop_lat), float(drop_lng))
        if err:
            return jsonify({'success': False, 'message': err}), 400
        for st_entry in quote['stores']:
            if str(st_entry['store']['owner_partner_id']) == str(request.user_id):
                return jsonify({'success': False, 'message': 'You cannot place an order from your own store.'}), 400

        if not (rzp_order_id and rzp_payment_id and rzp_signature):
            return jsonify({'success': False, 'message': 'Razorpay payment verification fields are required.'}), 400
        s.get_razorpay_client_and_key()
        if not s.config.RAZORPAY_KEY_SECRET:
            return jsonify({'success': False, 'message': 'Razorpay secret is not configured on server.'}), 503
        expected_sig = hmac.new(
            s.config.RAZORPAY_KEY_SECRET.encode(),
            f'{rzp_order_id}|{rzp_payment_id}'.encode(),
            hashlib.sha256,
        ).hexdigest()
        if not hmac.compare_digest(expected_sig, rzp_signature):
            return jsonify({'success': False, 'message': 'Invalid Razorpay signature.'}), 400

        now_dt = datetime.datetime.now(datetime.timezone.utc)
        now = now_dt.isoformat()
        expires_at = (now_dt + datetime.timedelta(hours=12)).isoformat()
        offer_expires_at = (now_dt + datetime.timedelta(seconds=STORE_OFFER_TIMEOUT_SECONDS)).isoformat()
        first_store = quote['stores'][0]['store']
        store_names = ' + '.join(x['storeName'] for x in quote['stores'])
        total_items = sum(len(x['items']) for x in quote['stores'])
        title = f'Multi-Store ({quote["storeCount"]} Stops • {total_items} items)'
        desc = f'Pickup from {store_names} and deliver to {drop_address}'

        cursor.execute(
            f'''
            INSERT INTO tasks
                (title, description, category, location_lat, location_lng, location_address,
                 drop_location_lat, drop_location_lng, drop_location_address,
                 price, service_charge, extra_stop_fee, multi_store_route_km,
                 posted_by, posted_at, expires_at, status,
                 store_id, order_type, is_prepaid, paid_at)
            VALUES ({PH}, {PH}, 'grocery', {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                    {PH}, {PH}, {PH}, 'pending_store_acceptance', {PH}, 'multi_store_delivery', TRUE, {PH})
            RETURNING id
            ''',
            (
                title, desc,
                float(first_store['lat']), float(first_store['lng']), first_store['address'],
                float(drop_lat), float(drop_lng), drop_address,
                quote['deliveryFee'], quote['posterPlatformFee'],
                quote['extraStopFee'], quote['totalRouteKm'],
                str(request.user_id), now, expires_at,
                int(first_store['id']), now,
            ),
        )
        task_id = s.dict_from_row(cursor.fetchone())['id']
        created_orders = []
        for st_entry in quote['stores']:
            sid = int(st_entry['storeId'])
            cursor.execute(
                f'''
                INSERT INTO store_orders
                    (task_id, store_id, stop_sequence, items_json, items_total, items_escrow_status,
                     status, offer_expires_at, fallback_attempt, tried_store_ids_json, created_at, updated_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, 'held', 'pending_store_acceptance', {PH}, 0, {PH}, {PH}, {PH})
                RETURNING id
                ''',
                (task_id, sid, st_entry['stopSequence'], json.dumps(st_entry['items']), st_entry['itemsAmount'], offer_expires_at, json.dumps([sid]), now, now),
            )
            so_id = s.dict_from_row(cursor.fetchone())['id']
            created_orders.append((st_entry['store']['owner_partner_id'], sid, so_id, st_entry['items'], st_entry['itemsAmount']))

        cursor.execute(
            f'''
            INSERT INTO task_escrow
                (task_id, poster_id, store_id, razorpay_order_id, razorpay_payment_id,
                 total_paid, items_amount, delivery_fee, poster_platform_fee,
                 partner_commission_pct, items_status, delivery_status, created_at, updated_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 10.00, 'held', 'held', {PH}, {PH})
            ''',
            (
                task_id, str(request.user_id), int(first_store['id']), rzp_order_id, rzp_payment_id,
                quote['totalPaid'], quote['itemsAmount'], quote['deliveryFee'], quote['posterPlatformFee'],
                now, now,
            ),
        )
        conn.commit()

    for owner_id, sid, so_id, items_list, amt in created_orders:
        _notify_store_new_order(owner_id, sid, so_id, task_id, items_list, amt, offer_expires_at)

    return jsonify({
        'success': True,
        'taskId': task_id,
        'storeOrderIds': [x[2] for x in created_orders],
        'offerExpiresAt': offer_expires_at,
        'escrowHeld': quote['totalPaid'],
    }), 201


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
    client, rzp_key_id = s.get_razorpay_client_and_key()
    if not client:
        return jsonify({'success': False, 'message': 'Payment gateway credentials not configured on server.'}), 503
    try:
        rzp_order = client.order.create({
            'amount': amount_paise,
            'currency': 'INR',
            'receipt': f'wm_store_{request.user_id}_{int(time.time())}',
            'payment_capture': 1,
            'notes': {
                'type': 'store_order',
                'storeId': str(store_id),
                'userId': str(request.user_id),
                'dropLat': str(drop_lat),
                'dropLng': str(drop_lng),
            },
        })
    except Exception as rzp_err:
        return jsonify({'success': False, 'message': f'Razorpay error: {rzp_err}'}), 502
    return jsonify({
        'success': True,
        'razorpayOrderId': rzp_order['id'],
        'razorpayKeyId': rzp_key_id,
        'amountPaise': amount_paise,
        'quote': quote,
    })


_MILESTONE_COLS_READY = False


def _format_utc_iso(val) -> str:
    """Serialize datetime/str from PostgreSQL TIMESTAMP as strict UTC ISO-8601."""
    if val is None:
        return ''
    if isinstance(val, datetime.datetime):
        dt = val if val.tzinfo else val.replace(tzinfo=datetime.timezone.utc)
        return dt.astimezone(datetime.timezone.utc).isoformat()
    s = str(val).strip()
    if s and ('T' in s or ' ' in s) and not s.endswith('Z') and '+' not in s:
        return s.replace(' ', 'T') + '+00:00'
    return s


def generate_unique_pickup_otp(cursor) -> str:
    """Generate a unique 4-digit Pickup OTP not currently used by any active/recent store order."""
    s = _srv()
    PH = s.PH
    for _ in range(40):
        candidate = str(1000 + secrets.randbelow(9000))
        if len(set(candidate)) == 1:
            continue
        cursor.execute(
            f"SELECT 1 FROM store_orders WHERE pickup_otp = {PH} AND status NOT IN ('delivered', 'cancelled') LIMIT 1",
            (candidate,),
        )
        if not cursor.fetchone():
            return candidate
    return str(1000 + secrets.randbelow(9000))


def ensure_store_order_milestone_cols(cursor, conn):
    global _MILESTONE_COLS_READY
    if _MILESTONE_COLS_READY:
        return
    try:
        cursor.execute('ALTER TABLE tasks ALTER COLUMN status TYPE VARCHAR(50)')
        for col_sql in (
            'ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS pickup_otp VARCHAR(6)',
            'ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS accepted_at TIMESTAMP',
            'ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS packed_at TIMESTAMP',
            'ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS reached_store_at TIMESTAMP',
            'ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS otp_verified_at TIMESTAMP',
            'ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS picked_up_at TIMESTAMP',
            'ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS reached_delivery_at TIMESTAMP',
            'ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS delivery_otp VARCHAR(6)',
            'ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS delivery_otp_verified_at TIMESTAMP',
            'ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS stop_sequence INTEGER DEFAULT 1',
            "ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS items_escrow_status VARCHAR(30) DEFAULT 'held'",
            'ALTER TABLE tasks ADD COLUMN IF NOT EXISTS reached_store_at TIMESTAMP',
            'ALTER TABLE tasks ADD COLUMN IF NOT EXISTS reached_delivery_at TIMESTAMP',
            'ALTER TABLE tasks ADD COLUMN IF NOT EXISTS delivery_otp VARCHAR(6)',
            'ALTER TABLE tasks ADD COLUMN IF NOT EXISTS delivery_otp_verified_at TIMESTAMP',
            'ALTER TABLE tasks ADD COLUMN IF NOT EXISTS extra_stop_fee DECIMAL(10,2) DEFAULT 0',
            'ALTER TABLE tasks ADD COLUMN IF NOT EXISTS multi_store_route_km DECIMAL(10,2) DEFAULT 0',
            'ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS reliability_score DECIMAL(5,2) DEFAULT 80.0',
            'ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS consecutive_accepts INTEGER DEFAULT 0',
            'ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS accepted_count INTEGER DEFAULT 0',
            'ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS rejected_count INTEGER DEFAULT 0',
            'ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS timeout_count INTEGER DEFAULT 0',
        ):
            cursor.execute(col_sql)
        conn.commit()
        _MILESTONE_COLS_READY = True
    except Exception:
        try:
            conn.rollback()
        except Exception:
            pass


def _emit_store_order_event(task_id: int, store_id: int, payload: dict):
    s = _srv()
    try:
        s.socketio.emit('store_order_updated', payload, room=f'task_{task_id}')
        s.socketio.emit('store_order_updated', payload, room=f'store_{store_id}')
    except Exception:
        pass


def _dispatch_store_order_to_delivery_partners(task_id: int):
    """Push eligible store delivery order to nearby verified Delivery Partners immediately."""
    s = _srv()
    PH = s.PH
    try:
        with s.get_db() as (cursor, conn):
            cursor.execute(
                f'''
                SELECT t.*, ps.owner_partner_id, ps.store_name
                FROM tasks t
                LEFT JOIN partner_stores ps ON ps.id = t.store_id
                WHERE t.id = {PH} AND t.status = 'active'
                ''',
                (task_id,),
            )
            row = cursor.fetchone()
            if not row:
                return
            task = s.dict_from_row(row)
            t_lat = task.get('location_lat')
            t_lng = task.get('location_lng')
            poster_id = str(task.get('posted_by') or '')
            store_owner = str(task.get('owner_partner_id') or '')

            cursor.execute(
                '''
                SELECT id, fcm_token, last_lat, last_lng, vehicle_verification_status, partner_category
                FROM users
                WHERE kyc_status IN ('approved', 'verified')
                   OR vehicle_verification_status = 'verified'
                '''
            )
            candidates = [s.dict_from_row(r) for r in cursor.fetchall()]

            now = _now_iso()
            notified_ids = []
            for user in candidates:
                uid = str(user['id'])
                if uid == poster_id or uid == store_owner:
                    continue
                ok, _, _ = partner_can_accept_category(
                    cursor,
                    uid,
                    task.get('category') or 'grocery',
                    task.get('title') or '',
                    task.get('description') or '',
                )
                if not ok:
                    continue
                dist_km = None
                if t_lat is not None and t_lng is not None and user.get('last_lat') is not None and user.get('last_lng') is not None:
                    dist_km = haversine_km(float(t_lat), float(t_lng), float(user['last_lat']), float(user['last_lng']))
                    if dist_km > 30.0:
                        continue
                gross_price = float(task.get('price') or 0)
                extra_stop = float(task.get('extra_stop_fee') or 0)
                route_part = max(0.0, gross_price - extra_stop)
                net_payout = round((route_part * (1.0 - GROCERY_PARTNER_COMMISSION_RATE)) + extra_stop, 2)
                n_title = 'New Store Delivery Task! 🛵'
                n_body = f'Pickup from {task.get("store_name") or "Partner Store"} • Earn ₹{net_payout:.0f}'
                try:
                    cursor.execute(
                        f'''
                        INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                        VALUES ({PH}, {PH}, 'nearby_task', {PH}, {PH}, 'unread', {PH}, {PH})
                        ''',
                        (uid, task_id, n_title, n_body, json.dumps({'type': 'nearby_task', 'taskId': task_id}), now),
                    )
                except Exception:
                    pass
                notified_ids.append((uid, dist_km))
            conn.commit()

        gross_price = float(task.get('price') or 0)
        extra_stop = float(task.get('extra_stop_fee') or 0)
        route_part = max(0.0, gross_price - extra_stop)
        net_payout = round((route_part * (1.0 - GROCERY_PARTNER_COMMISSION_RATE)) + extra_stop, 2)
        for uid, dist_km in notified_ids:
            try:
                s.send_fcm_to_user(
                    uid,
                    'New Store Delivery Task! 🛵',
                    f'Pickup from {task.get("store_name") or "Partner Store"} • Earn ₹{net_payout:.0f}',
                    data={
                        'type': 'nearby_task',
                        'task_id': str(task_id),
                        'title': str(task.get('title') or ''),
                        'category': str(task.get('category') or 'grocery'),
                        'price': str(gross_price),
                        'net_price': str(net_payout),
                        'address': str(task.get('location_address') or ''),
                        'lat': str(t_lat) if t_lat is not None else '',
                        'lng': str(t_lng) if t_lng is not None else '',
                        'distance_km': f'{dist_km:.1f}' if dist_km is not None else '',
                    },
                    channel='workmate4u_matched',
                    app_type='partner',
                )
            except Exception:
                pass
        if notified_ids:
            offer_payload = {
                'task_id': str(task_id),
                'posted_by': poster_id,
                'category': str(task.get('category') or 'grocery'),
                'price': gross_price,
                'net_price': net_payout,
                'title': str(task.get('title') or ''),
                'description': str(task.get('description') or ''),
                'address': str(task.get('location_address') or ''),
                'drop_location_address': str(task.get('drop_location_address') or ''),
                'order_type': str(task.get('order_type') or 'store_delivery'),
                'store_name': str(task.get('store_name') or ''),
                'lat': float(t_lat) if t_lat is not None else None,
                'lng': float(t_lng) if t_lng is not None else None,
                'require_verified_skill': False,
                'target_user_ids': [u for u, _ in notified_ids],
            }
            for uid, _ in notified_ids:
                try:
                    s.socketio.emit('new_task_offer', offer_payload, room=f'user_{uid}')
                except Exception:
                    pass
            try:
                s.socketio.emit('new_task_offer', offer_payload)
            except Exception:
                pass
                pass
    except Exception as disp_err:
        print(f'⚠️ _dispatch_store_order_to_delivery_partners({task_id}) error: {disp_err}')


def _notify_store_new_order(store_owner_id: str, store_id: int, store_order_id: int, task_id: int, items: list, items_total: float, expires_at: str, is_garage: bool = False):
    s = _srv()
    PH = s.PH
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
        with s.get_db() as (cursor, conn):
            cursor.execute(
                f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, 'new_store_order', {PH}, {PH}, 'unread', {PH}, {PH})
                ''',
                (
                    str(store_owner_id),
                    task_id,
                    'New Store Order! 🔔',
                    f'{len(items)} item(s) • ₹{items_total:.0f}. Tap to accept within 120s.',
                    json.dumps(payload),
                    _now_iso(),
                ),
            )
            conn.commit()
    except Exception:
        pass
    try:
        s.socketio.emit('new_store_order', payload, room=f'store_{store_id}')
        s.socketio.emit('new_store_order', {**payload, 'target_user_id': str(store_owner_id)}, room=f'user_{store_owner_id}')
    except Exception:
        pass
    s.send_fcm_to_user(
        store_owner_id,
        'New Store Order! 🔔',
        f'{len(items)} item(s) • ₹{items_total:.0f}. Tap to accept within 120s.',
        data=payload,
        channel='workmate4u_store_alarm',
        app_type='partner',
    )


def _insert_store_order_records(
    cursor,
    conn,
    poster_id: str,
    store_id: int,
    quote: dict,
    drop_lat: float,
    drop_lng: float,
    drop_address: str,
    rzp_order_id,
    rzp_payment_id,
):
    """Create prepaid Task + StoreOrder + TaskEscrow rows atomically."""
    s = _srv()
    PH = s.PH
    store = quote['store']
    total_paid = quote['totalPaid']
    now_dt = datetime.datetime.now(datetime.timezone.utc)
    now = now_dt.isoformat()
    expires_at = (now_dt + datetime.timedelta(hours=12)).isoformat()
    offer_expires_at = (now_dt + datetime.timedelta(seconds=STORE_OFFER_TIMEOUT_SECONDS)).isoformat()

    raw_cat = str(store.get('category') or 'grocery').strip().lower()
    if raw_cat in ('grocery', 'groceries', 'vegetable_shop', 'vegetables', 'dairy', 'milk', 'bakery', 'supermarket'):
        task_cat = 'grocery'
    elif raw_cat in ('shopping', 'clothing', 'apparel'):
        task_cat = 'shopping'
    else:
        task_cat = 'shopping'
    title = f'{store["store_name"]} Order ({len(quote["items"])} items)'.strip()
    desc = f'Deliver order from {store["store_name"]} to {drop_address}'.strip()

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
            str(poster_id), now, expires_at,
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
            task_id, str(poster_id), store_id, rzp_order_id, rzp_payment_id,
            total_paid, quote['itemsAmount'], quote['deliveryFee'], quote['posterPlatformFee'], now, now,
        ),
    )
    conn.commit()
    return task_id, store_order_id, offer_expires_at


@partner_bp.route('/api/poster/store-orders/verify-or-recover', methods=['POST'])
def verify_or_recover_store_order():
    """Recover or finalize a prepaid store order when Android UPI return drops Razorpay SDK callback."""
    s = _srv()
    return s.require_auth(s.require_app('poster')(_verify_or_recover_store_order))()


def _verify_or_recover_store_order():
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    store_id = int(data.get('storeId') or 0)
    items = data.get('items') or []
    drop_lat = data.get('dropLat')
    drop_lng = data.get('dropLng')
    drop_address = (data.get('dropAddress') or '').strip()
    rzp_order_id = (data.get('razorpayOrderId') or '').strip()

    if not rzp_order_id or not store_id or drop_lat is None or drop_lng is None or not drop_address:
        return jsonify({'success': False, 'message': 'razorpayOrderId, storeId, dropLat, dropLng, and dropAddress are required.'}), 400

    with s.get_db() as (cursor, conn):
        ensure_store_order_milestone_cols(cursor, conn)
        cursor.execute(
            f'''
            SELECT te.task_id, so.id AS store_order_id, so.offer_expires_at, te.total_paid
            FROM task_escrow te
            LEFT JOIN store_orders so ON so.task_id = te.task_id
            WHERE te.razorpay_order_id = {PH}
            LIMIT 1
            ''',
            (rzp_order_id,),
        )
        existing = cursor.fetchone()
        if existing:
            ex = s.dict_from_row(existing)
            return jsonify({
                'success': True,
                'taskId': ex['task_id'],
                'storeOrderId': ex.get('store_order_id'),
                'offerExpiresAt': ex.get('offer_expires_at'),
                'escrowHeld': float(ex.get('total_paid') or 0),
                'recovered': True,
            }), 200

    client, _ = s.get_razorpay_client_and_key()
    if not client:
        return jsonify({'success': False, 'message': 'Razorpay client unavailable'}), 503

    captured_payment = None
    try:
        pay_list = client.order.payments(rzp_order_id) or {}
        for item in pay_list.get('items') or []:
            st = (item.get('status') or '').lower()
            if st in ('captured', 'authorized'):
                captured_payment = item
                break
    except Exception as rzp_err:
        return jsonify({'success': False, 'status': 'pending', 'message': f'Razorpay lookup error: {rzp_err}'}), 200

    if not captured_payment:
        return jsonify({'success': False, 'status': 'pending'}), 200

    rzp_payment_id = captured_payment.get('id')
    with s.get_db() as (cursor, conn):
        ensure_store_order_milestone_cols(cursor, conn)
        if rzp_payment_id:
            cursor.execute(
                f'''
                SELECT te.task_id, so.id AS store_order_id, so.offer_expires_at, te.total_paid
                FROM task_escrow te
                LEFT JOIN store_orders so ON so.task_id = te.task_id
                WHERE te.razorpay_payment_id = {PH}
                LIMIT 1
                ''',
                (rzp_payment_id,),
            )
            ex_row = cursor.fetchone()
            if ex_row:
                ex = s.dict_from_row(ex_row)
                return jsonify({
                    'success': True,
                    'taskId': ex['task_id'],
                    'storeOrderId': ex.get('store_order_id'),
                    'offerExpiresAt': ex.get('offer_expires_at'),
                    'escrowHeld': float(ex.get('total_paid') or 0),
                    'recovered': True,
                }), 200

        quote, err = _compute_quote(cursor, store_id, items, float(drop_lat), float(drop_lng))
        if err:
            return jsonify({'success': False, 'message': err}), 400
        store = quote['store']
        if str(store['owner_partner_id']) == str(request.user_id):
            return jsonify({'success': False, 'message': 'You cannot place an order from your own store.'}), 400

        task_id, store_order_id, offer_expires_at = _insert_store_order_records(
            cursor, conn, str(request.user_id), store_id, quote,
            float(drop_lat), float(drop_lng), drop_address, rzp_order_id, rzp_payment_id,
        )

    _notify_store_new_order(
        store['owner_partner_id'], store_id, store_order_id, task_id,
        quote['items'], quote['itemsAmount'], offer_expires_at,
    )
    return jsonify({
        'success': True,
        'taskId': task_id,
        'storeOrderId': store_order_id,
        'offerExpiresAt': offer_expires_at,
        'escrowHeld': quote['totalPaid'],
        'storeName': store['store_name'],
        'recovered': True,
    }), 201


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
        ensure_store_order_milestone_cols(cursor, conn)
        if rzp_payment_id:
            cursor.execute(
                f'''
                SELECT te.task_id, so.id AS store_order_id, so.offer_expires_at, te.total_paid
                FROM task_escrow te
                LEFT JOIN store_orders so ON so.task_id = te.task_id
                WHERE te.razorpay_payment_id = {PH}
                LIMIT 1
                ''',
                (rzp_payment_id,),
            )
            existing_escrow = cursor.fetchone()
            if existing_escrow:
                ex = s.dict_from_row(existing_escrow)
                return jsonify({
                    'success': True,
                    'taskId': ex['task_id'],
                    'storeOrderId': ex.get('store_order_id'),
                    'offerExpiresAt': ex.get('offer_expires_at'),
                    'escrowHeld': float(ex.get('total_paid') or 0),
                }), 200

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
            s.get_razorpay_client_and_key()
            if not s.config.RAZORPAY_KEY_SECRET:
                return jsonify({'success': False, 'message': 'Razorpay secret is not configured on server.'}), 503
            expected_sig = hmac.new(
                s.config.RAZORPAY_KEY_SECRET.encode(),
                f'{rzp_order_id}|{rzp_payment_id}'.encode(),
                hashlib.sha256,
            ).hexdigest()
            if not hmac.compare_digest(expected_sig, rzp_signature):
                return jsonify({'success': False, 'message': 'Invalid Razorpay signature.'}), 400
        else:
            return jsonify({
                'success': False,
                'message': 'Grocery & Shopping orders require upfront Razorpay payment (wallet payment is disabled).'
            }), 400

        task_id, store_order_id, offer_expires_at = _insert_store_order_records(
            cursor, conn, str(request.user_id), store_id, quote,
            float(drop_lat), float(drop_lng), drop_address, rzp_order_id, rzp_payment_id,
        )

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
        'storeName': store['store_name'],
    }), 201


@partner_bp.route('/api/partner/stores/<int:store_id>/orders', methods=['GET'])
def list_store_orders(store_id):
    s = _srv()
    return s.require_auth(s.require_app('partner')(_list_store_orders))(store_id)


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
        txt = f'{title} {description}'.lower()
        for cand in GARAGE_VEHICLE_TYPES_VALID:
            if cand in txt:
                vtype = cand
                break

    items_list = []
    if isinstance(services, list) and services:
        for sv in services:
            if isinstance(sv, dict):
                items_list.append({
                    'name': sv.get('name') or 'Vehicle Service',
                    'unit': sv.get('unit') or '1 service',
                    'quantity': int(sv.get('quantity') or 1),
                    'lineTotal': float(sv.get('lineTotal') or sv.get('price') or 0),
                })
    if not items_list:
        items_list = [{
            'name': title or 'Vehicle Service',
            'unit': '1 service',
            'quantity': 1,
            'lineTotal': float(price or 0),
        }]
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


def _list_store_orders(store_id):
    s = _srv()
    PH = s.PH
    process_expired_store_offers()
    available_tasks = []
    with s.get_db() as (cursor, conn):
        ensure_store_order_milestone_cols(cursor, conn)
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
            SELECT so.*, t.title, t.drop_location_address, t.accepted_by AS delivery_partner_id,
                   t.status AS task_status,
                   dp.name AS delivery_partner_name, dp.phone AS delivery_partner_phone,
                   u.name AS poster_name, u.phone AS poster_phone
            FROM store_orders so
            JOIN tasks t ON t.id = so.task_id
            LEFT JOIN users dp ON dp.id = t.accepted_by
            LEFT JOIN users u ON u.id = t.posted_by
            WHERE so.store_id = {PH}
            ORDER BY so.created_at DESC
            LIMIT 50
            ''',
            (store_id,),
        )
        orders = []
        for r in cursor.fetchall():
            ord_dict = s.dict_from_row(r)
            if ord_dict.get('offer_expires_at') is not None:
                ord_dict['offer_expires_at'] = _format_utc_iso(ord_dict['offer_expires_at'])
            for ts_col in ('accepted_at', 'packed_at', 'reached_store_at', 'otp_verified_at', 'picked_up_at', 'created_at', 'updated_at'):
                if isinstance(ord_dict.get(ts_col), datetime.datetime):
                    ord_dict[ts_col] = _format_utc_iso(ord_dict[ts_col])
            orders.append(ord_dict)

        if (store_info.get('category') or '').lower() == 'garage':
            g_types = set(_parse_garage_vehicle_types(store_info.get('garage_vehicle_types')))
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
                WHERE LOWER(t.category) IN ('vehicle', 'vehicle_service', 'garage', 'auto_repair')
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
    try:
        cursor.execute('SAVEPOINT sp_store_score')
        if accepted:
            cursor.execute(
                f'''
                UPDATE partner_stores
                SET consecutive_accepts = COALESCE(consecutive_accepts, 0) + 1,
                    accepted_count = COALESCE(accepted_count, 0) + 1,
                    reliability_score = LEAST(100.0, COALESCE(reliability_score, 80.0) + 2.0 + CASE WHEN (COALESCE(consecutive_accepts, 0) + 1) % 5 = 0 THEN 5.0 ELSE 0.0 END),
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
                    {col} = COALESCE({col}, 0) + 1,
                    reliability_score = GREATEST(0.0, COALESCE(reliability_score, 80.0) - 6.0),
                    updated_at = {PH}
                WHERE id = {PH}
                ''',
                (now, store_id),
            )
        cursor.execute('RELEASE SAVEPOINT sp_store_score')
    except Exception as score_err:
        print(f'[StoreScore] Non-fatal score update skipped: {score_err}')
        try:
            cursor.execute('ROLLBACK TO SAVEPOINT sp_store_score')
        except Exception:
            pass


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
        (poster_wallet['id'], str(escrow['poster_id']), refund_amount, new_bal, f'Auto-refund for task #{task_id} (no 5 km store accepted)', task_id, now),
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
    try:
        with s.get_db() as (cursor, conn):
            ensure_store_order_milestone_cols(cursor, conn)
            cursor.execute(
                f'''
                SELECT so.*, ps.owner_partner_id, ps.store_name
                FROM store_orders so
                JOIN partner_stores ps ON ps.id = so.store_id
                WHERE so.id = {PH}
                FOR UPDATE OF so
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

            if action == 'accept':
                pickup_otp = generate_unique_pickup_otp(cursor)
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
                    f"SELECT id, status FROM store_orders WHERE task_id = {PH}",
                    (order['task_id'],),
                )
                siblings = [s.dict_from_row(r) for r in cursor.fetchall()]
                pending_others = any(
                    str(sb['status']) == 'pending_store_acceptance' and int(sb['id']) != int(order_id)
                    for sb in siblings
                )
                if not pending_others:
                    cursor.execute(
                        f"UPDATE tasks SET status = 'active' WHERE id = {PH}",
                        (order['task_id'],),
                    )
                cursor.execute(f'SELECT posted_by FROM tasks WHERE id = {PH}', (order['task_id'],))
                task_row = cursor.fetchone()
                poster_id = s.dict_from_row(task_row)['posted_by'] if task_row else None
                conn.commit()

                _emit_store_order_event(
                    int(order['task_id']),
                    int(order['store_id']),
                    {
                        'taskId': order['task_id'],
                        'storeOrderId': order_id,
                        'status': 'accepted_packing',
                        'storeName': order['store_name'],
                    },
                )
                if poster_id:
                    s.send_fcm_to_user(
                        poster_id,
                        'Store Accepted Your Order! 🛍️',
                        f'{order["store_name"]} is packing your order.' + (' Waiting for remaining store(s).' if pending_others else ' Delivery partner will be assigned shortly.'),
                        data={'type': 'store_order_accepted', 'taskId': str(order['task_id'])},
                        app_type='poster',
                    )
                if not pending_others:
                    _dispatch_store_order_to_delivery_partners(int(order['task_id']))
                return jsonify({
                    'success': True,
                    'status': 'accepted_packing',
                    'pickupOtp': pickup_otp,
                    'taskId': order['task_id'],
                })

            outcome = _fallback_or_refund_store_order(cursor, conn, order, is_timeout=False)
            return jsonify({'success': True, 'status': 'rejected', **outcome})
    except Exception as exc:
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Could not process store order: {exc}'}), 500


def _release_store_handover_escrow_locked(cursor, order: dict, delivery_partner_id: str, now: str):
    """Atomic Stage 1 Settlement: 100% items_amount released from Workmate4u escrow to Store wallet."""
    s = _srv()
    PH = s.PH
    order_id = int(order['id'])
    task_id = int(order['task_id'])

    cursor.execute(
        f'SELECT * FROM task_escrow WHERE task_id = {PH} FOR UPDATE',
        (task_id,),
    )
    escrow_row = cursor.fetchone()
    if not escrow_row:
        raise ValueError('Escrow payment record not found for this order.')
    escrow = s.dict_from_row(escrow_row)
    stop_escrow_status = str(order.get('items_escrow_status') or 'held')
    if stop_escrow_status != 'held' or (escrow['items_status'] != 'held' and float(order.get('items_total') or 0) <= 0):
        raise ValueError('Items payment already processed.')

    items_amount = float(order.get('items_total') or escrow.get('items_amount') or 0)
    store_owner_id = str(order['owner_partner_id'])
    store_wallet = s.get_or_create_wallet(store_owner_id, wallet_role='store')
    new_store_bal = round(float(store_wallet.get('balance') or 0) + items_amount, 2)

    cursor.execute(
        f'''
        UPDATE wallets
        SET balance = {PH}, total_earned = COALESCE(total_earned, 0) + {PH}, updated_at = {PH}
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
            f'100% Store payout (0% margin) for Order #{order_id} (Task #{task_id})',
            task_id, now,
        ),
    )
    cursor.execute(
        f"UPDATE store_orders SET status = 'picked_up', items_escrow_status = 'released_to_store', picked_up_at = {PH}, updated_at = {PH} WHERE id = {PH}",
        (now, now, order_id),
    )
    cursor.execute(
        f"SELECT COUNT(*) AS remaining FROM store_orders WHERE task_id = {PH} AND status NOT IN ('rejected', 'cancelled') AND COALESCE(items_escrow_status, 'held') = 'held'",
        (task_id,),
    )
    rem_row = s.dict_from_row(cursor.fetchone())
    if int(rem_row.get('remaining') or 0) == 0:
        cursor.execute(
            f"UPDATE task_escrow SET items_status = 'released_to_store', items_released_at = {PH}, partner_id = {PH}, updated_at = {PH} WHERE task_id = {PH}",
            (now, delivery_partner_id, now, task_id),
        )
    else:
        cursor.execute(
            f"UPDATE task_escrow SET partner_id = {PH}, updated_at = {PH} WHERE task_id = {PH}",
            (delivery_partner_id, now, task_id),
        )
    cursor.execute(
        f'''
        INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
        VALUES ({PH}, {PH}, 'payment_received', {PH}, {PH}, 'unread', {PH}, {PH})
        ''',
        (
            store_owner_id,
            task_id,
            'Payment Received! 💰',
            f'Order #{order_id} handed over. ₹{items_amount:.2f} credited to your Workmate4u Store wallet.',
            json.dumps({'type': 'payment_received', 'taskId': task_id, 'storeOrderId': order_id, 'amount': items_amount}),
            now,
        ),
    )
    return items_amount, new_store_bal


def _notify_handover_completed(order: dict, items_amount: float):
    s = _srv()
    order_id = int(order['id'])
    task_id = int(order['task_id'])
    store_id = int(order['store_id'])
    store_name = order.get('store_name') or 'Partner Store'
    dp_name = order.get('delivery_partner_name') or 'Delivery Partner'
    _emit_store_order_event(
        task_id,
        store_id,
        {
            'taskId': task_id,
            'storeOrderId': order_id,
            'status': 'picked_up',
            'storeCredited': items_amount,
        },
    )
    s.send_fcm_to_user(
        order['owner_partner_id'],
        'Payment Received! 💰',
        f'Order #{order_id} handed over. ₹{items_amount:.2f} credited to your Workmate4u Store wallet.',
        data={'type': 'payment_received', 'taskId': str(task_id), 'storeOrderId': str(order_id), 'amount': str(items_amount)},
        channel='workmate4u_payment',
        app_type='partner',
    )
    if order.get('posted_by'):
        s.send_fcm_to_user(
            order['posted_by'],
            'Order Picked Up! 🛵',
            f'{dp_name} picked up your order from {store_name} and will reach your delivery location soon.',
            data={'type': 'order_picked_up', 'taskId': str(task_id)},
            channel='workmate4u_main',
            app_type='poster',
        )
    if order.get('accepted_by'):
        s.send_fcm_to_user(
            order['accepted_by'],
            'Handover Confirmed! 📦',
            f'Order #{order_id} handed over to you. Head to delivery location.',
            data={'type': 'order_picked_up_partner', 'taskId': str(task_id)},
            channel='workmate4u_main',
            app_type='partner',
        )


def _fetch_locked_store_order(cursor, order_id: int) -> dict | None:
    """Lock a store_orders row with store/task/delivery-partner metadata (PG-safe FOR UPDATE OF so)."""
    s = _srv()
    PH = s.PH
    ensure_store_order_milestone_cols(cursor, cursor.connection)
    cursor.execute(
        f'''
        SELECT so.*, ps.owner_partner_id, ps.store_name, t.posted_by, t.accepted_by,
               dp.name AS delivery_partner_name
        FROM store_orders so
        JOIN partner_stores ps ON ps.id = so.store_id
        JOIN tasks t ON t.id = so.task_id
        LEFT JOIN users dp ON dp.id = t.accepted_by
        WHERE so.id = {PH}
        FOR UPDATE OF so
        ''',
        (order_id,),
    )
    row = cursor.fetchone()
    return s.dict_from_row(row) if row else None


@partner_bp.route('/api/partner/store-orders/<int:order_id>/mark-packed', methods=['POST'])
def mark_store_order_packed(order_id):
    """Store Partner marks order as packed."""
    s = _srv()
    return s.require_auth(s.require_app('partner')(_mark_store_order_packed))(order_id)


def _mark_store_order_packed(order_id):
    s = _srv()
    PH = s.PH
    now = _now_iso()
    try:
        with s.get_db() as (cursor, conn):
            order = _fetch_locked_store_order(cursor, order_id)
            if not order:
                return jsonify({'success': False, 'message': 'Store order not found'}), 404
            if str(order['owner_partner_id']) != str(request.user_id):
                return jsonify({'success': False, 'message': 'Not authorized for this store'}), 403
            if order['status'] not in ('accepted_packing', 'packed'):
                return jsonify({'success': False, 'message': f'Cannot mark packed in status {order["status"]}'}), 409

            cursor.execute(
                f"UPDATE store_orders SET status = 'packed', packed_at = COALESCE(packed_at, {PH}), updated_at = {PH} WHERE id = {PH}",
                (now, now, order_id),
            )
            conn.commit()
    except Exception as exc:
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Could not mark order packed: {exc}'}), 500

    _emit_store_order_event(
        int(order['task_id']),
        int(order['store_id']),
        {'taskId': order['task_id'], 'storeOrderId': order_id, 'status': 'packed', 'packedAt': now},
    )
    if order.get('posted_by'):
        s.send_fcm_to_user(
            order['posted_by'],
            'Order Packed! 📦',
            f'Your order at {order["store_name"]} is packed and ready for pickup.',
            data={'type': 'store_order_packed', 'taskId': str(order['task_id'])},
            channel='workmate4u_main',
            app_type='poster',
        )
    return jsonify({'success': True, 'status': 'packed', 'packedAt': now})


@partner_bp.route('/api/partner/store-orders/<int:order_id>/reached-store', methods=['POST'])
def mark_delivery_reached_store(order_id):
    """Delivery Partner marks arrival at the Partner Store."""
    s = _srv()
    return s.require_auth(s.require_app('partner')(_mark_delivery_reached_store))(order_id)


def _mark_delivery_reached_store(order_id):
    s = _srv()
    PH = s.PH
    now = _now_iso()
    try:
        with s.get_db() as (cursor, conn):
            order = _fetch_locked_store_order(cursor, order_id)
            if not order:
                return jsonify({'success': False, 'message': 'Store order not found'}), 404
            if str(order.get('accepted_by')) != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only the assigned Delivery Partner can mark arrival.'}), 403
            if order['status'] in ('picked_up', 'delivered', 'cancelled'):
                return jsonify({'success': False, 'message': f'Order is already {order["status"]}'}), 409

            pickup_otp = str(order.get('pickup_otp') or '').strip()
            if not pickup_otp:
                pickup_otp = generate_unique_pickup_otp(cursor)
            cursor.execute(
                f"UPDATE store_orders SET reached_store_at = COALESCE(reached_store_at, {PH}), pickup_otp = COALESCE(NULLIF(pickup_otp, ''), {PH}), updated_at = {PH} WHERE id = {PH}",
                (now, pickup_otp, now, order_id),
            )
            conn.commit()
    except Exception as exc:
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Could not mark store arrival: {exc}'}), 500

    dp_name = order.get('delivery_partner_name') or 'Delivery Partner'
    _emit_store_order_event(
        int(order['task_id']),
        int(order['store_id']),
        {'taskId': order['task_id'], 'storeOrderId': order_id, 'reachedStoreAt': now},
    )
    if order.get('posted_by'):
        s.send_fcm_to_user(
            order['posted_by'],
            'Delivery Partner Reached Store! 🛵',
            f'{dp_name} has reached {order["store_name"]} to collect your order.',
            data={'type': 'delivery_reached_store', 'taskId': str(order['task_id'])},
            channel='workmate4u_main',
            app_type='poster',
        )
    s.send_fcm_to_user(
        order['owner_partner_id'],
        'Delivery Partner Arrived! 🛵',
        f'{dp_name} reached your store for Order #{order_id}. Pickup OTP: {order.get("pickup_otp") or ""}',
        data={'type': 'delivery_reached_store', 'taskId': str(order['task_id']), 'storeOrderId': str(order_id)},
        channel='workmate4u_main',
        app_type='partner',
    )
    return jsonify({'success': True, 'reachedStoreAt': now, 'pickupOtp': pickup_otp})


@partner_bp.route('/api/partner/store-orders/<int:order_id>/verify-otp', methods=['POST'])
def verify_store_pickup_otp(order_id):
    """Delivery Partner verifies the 4-digit Pickup OTP shown by Store Owner prior to handover."""
    s = _srv()
    return s.require_auth(s.require_app('partner')(_verify_store_pickup_otp))(order_id)


def _verify_store_pickup_otp(order_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    otp = (data.get('pickupOtp') or data.get('pickup_otp') or '').strip()
    now = _now_iso()
    try:
        with s.get_db() as (cursor, conn):
            order = _fetch_locked_store_order(cursor, order_id)
            if not order:
                return jsonify({'success': False, 'message': 'Store order not found'}), 404
            uid = str(request.user_id)
            is_owner = str(order.get('owner_partner_id') or '') == uid
            is_dp = str(order.get('accepted_by') or '') == uid
            if not is_owner and not is_dp:
                return jsonify({'success': False, 'message': 'Only the Store Partner or assigned Delivery Partner can verify pickup OTP.'}), 403
            if not order.get('accepted_by'):
                return jsonify({'success': False, 'message': 'Wait for a Delivery Partner to accept this order first.'}), 409
            if order['status'] not in ('accepted_packing', 'packed'):
                return jsonify({'success': False, 'message': f'Order cannot be verified in status {order["status"]}'}), 409
            if not otp or otp != str(order.get('pickup_otp') or '').strip():
                return jsonify({'success': False, 'message': 'Invalid 4-digit Pickup OTP.'}), 400

            cursor.execute(
                f"UPDATE store_orders SET otp_verified_at = COALESCE(otp_verified_at, {PH}), reached_store_at = COALESCE(reached_store_at, {PH}), updated_at = {PH} WHERE id = {PH}",
                (now, now, now, order_id),
            )
            conn.commit()
    except Exception as exc:
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Could not verify pickup OTP: {exc}'}), 500

    _emit_store_order_event(
        int(order['task_id']),
        int(order['store_id']),
        {'taskId': order['task_id'], 'storeOrderId': order_id, 'otpVerifiedAt': now},
    )
    if order.get('accepted_by'):
        s.send_fcm_to_user(
            order['accepted_by'],
            'Pickup OTP Verified! ✅',
            f'Store verified your OTP for Order #{order_id}. Collect order upon handover.',
            data={'type': 'store_otp_verified', 'taskId': str(order['task_id']), 'storeOrderId': str(order_id)},
            channel='workmate4u_main',
            app_type='partner',
        )
    if order.get('owner_partner_id') and str(order.get('owner_partner_id')) != str(request.user_id):
        s.send_fcm_to_user(
            order['owner_partner_id'],
            'Pickup OTP Verified! ✅',
            f'Delivery partner verified OTP for Order #{order_id}. Tap Handover to release your store payment.',
            data={'type': 'store_otp_verified', 'taskId': str(order['task_id']), 'storeOrderId': str(order_id)},
            channel='workmate4u_main',
            app_type='partner',
        )
    return jsonify({'success': True, 'otpVerifiedAt': now})


@partner_bp.route('/api/partner/store-orders/<int:order_id>/handover', methods=['POST'])
def handover_store_order(order_id):
    """Store Partner marks order handed over after Delivery Partner OTP verification -> credits Store wallet."""
    s = _srv()
    return s.require_auth(s.require_app('partner')(_handover_store_order))(order_id)


def _handover_store_order(order_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    otp = (data.get('pickupOtp') or data.get('pickup_otp') or '').strip()
    now = _now_iso()

    try:
        with s.get_db() as (cursor, conn):
            order = _fetch_locked_store_order(cursor, order_id)
            if not order:
                return jsonify({'success': False, 'message': 'Store order not found'}), 404
            if str(order['owner_partner_id']) != str(request.user_id):
                return jsonify({'success': False, 'message': 'Not authorized for this store'}), 403
            if order['status'] not in ('accepted_packing', 'packed'):
                return jsonify({'success': False, 'message': f'Cannot handover order in status {order["status"]}'}), 409
            if not order.get('accepted_by'):
                return jsonify({'success': False, 'message': 'Wait for a Delivery Partner to accept the task first.'}), 409
            if not order.get('otp_verified_at'):
                if not otp or otp != str(order.get('pickup_otp') or '').strip():
                    return jsonify({'success': False, 'message': 'Delivery Partner must verify the Pickup OTP before handover.'}), 400
                cursor.execute(
                    f"UPDATE store_orders SET otp_verified_at = {PH} WHERE id = {PH}",
                    (now, order_id),
                )

            try:
                items_amount, new_store_bal = _release_store_handover_escrow_locked(cursor, order, str(order['accepted_by']), now)
            except ValueError as err:
                return jsonify({'success': False, 'message': str(err)}), 409
            conn.commit()
    except Exception as exc:
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Could not complete store handover: {exc}'}), 500

    _notify_handover_completed(order, items_amount)
    return jsonify({'success': True, 'status': 'picked_up', 'storeCredited': items_amount, 'newStoreWalletBalance': new_store_bal})


@partner_bp.route('/api/partner/store-orders/<int:order_id>/pickup', methods=['POST'])
def mark_store_order_picked_up(order_id):
    """Stage 1 Settlement fallback: Delivery Partner enters 4-digit Pickup OTP -> releases items_amount to Store wallet."""
    s = _srv()
    return s.require_auth(s.require_app('partner')(_mark_store_order_picked_up))(order_id)


def _mark_store_order_picked_up(order_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    otp = (data.get('pickupOtp') or data.get('pickup_otp') or '').strip()
    now = _now_iso()

    try:
        with s.get_db() as (cursor, conn):
            order = _fetch_locked_store_order(cursor, order_id)
            if not order:
                return jsonify({'success': False, 'message': 'Store order not found'}), 404

            if str(order.get('accepted_by')) != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only the assigned Delivery Partner can mark pickup.'}), 403
            if order['status'] not in ('accepted_packing', 'packed', 'handed_over'):
                return jsonify({'success': False, 'message': f'Cannot pick up order in status {order["status"]}'}), 409
            if not order.get('otp_verified_at'):
                if not otp or otp != str(order.get('pickup_otp') or '').strip():
                    return jsonify({'success': False, 'message': 'Store Partner must verify your Pickup OTP before you can mark Order Picked Up.'}), 400

            cursor.execute(
                f"UPDATE store_orders SET otp_verified_at = COALESCE(otp_verified_at, {PH}), reached_store_at = COALESCE(reached_store_at, {PH}) WHERE id = {PH}",
                (now, now, order_id),
            )
            try:
                items_amount, new_store_bal = _release_store_handover_escrow_locked(cursor, order, str(request.user_id), now)
            except ValueError as err:
                return jsonify({'success': False, 'message': str(err)}), 409
            conn.commit()
    except Exception as exc:
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Could not mark order picked up: {exc}'}), 500

    _notify_handover_completed(order, items_amount)
    return jsonify({'success': True, 'storeCredited': items_amount, 'newStoreWalletBalance': new_store_bal})


def _release_delivery_escrow_locked(cursor, escrow: dict, now: str):
    """Atomic Stage 2 Settlement for Grocery & Shopping orders:
    - Credits Delivery Partner wallet with gross delivery_fee, then deducts 10% platform fee (incl. GST)
      (net 90% to Delivery Partner).
    - Credits Workmate4u platform wallet ('1') with 10% commission + flat ₹8 poster platform fee (incl. GST).
    - Updates Delivery Partner's tasks_completed and total_earnings, and clears pending verify notifications.
    """
    s = _srv()
    PH = s.PH
    task_id = escrow['task_id']
    delivery_fee = float(escrow['delivery_fee'])
    poster_fee = float(escrow.get('poster_platform_fee') if escrow.get('poster_platform_fee') is not None else GROCERY_POSTER_PLATFORM_FEE)
    comm_rate = GROCERY_PARTNER_COMMISSION_RATE
    commission = round(delivery_fee * comm_rate, 2)
    partner_net = round(delivery_fee - commission, 2)

    partner_id = str(escrow['partner_id'])
    partner_wallet = s.get_or_create_wallet(partner_id, wallet_role='partner')
    partner_bal = float(partner_wallet.get('balance') or 0)
    partner_bal_after_credit = round(partner_bal + delivery_fee, 2)
    new_partner_bal = round(partner_bal_after_credit - commission, 2)

    cursor.execute(
        f'''
        UPDATE wallets
        SET balance = {PH}, total_earned = COALESCE(total_earned, 0) + {PH}, updated_at = {PH}
        WHERE id = {PH}
        ''',
        (new_partner_bal, delivery_fee, now, partner_wallet['id']),
    )
    cursor.execute(
        f'''
        INSERT INTO wallet_transactions
            (wallet_id, user_id, type, amount, balance_after, description, reference_id, task_id, created_at)
        VALUES ({PH}, {PH}, 'credit', {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''',
        (
            partner_wallet['id'], partner_id, delivery_fee, partner_bal_after_credit,
            f'Delivery payout received for Task #{task_id}: ₹{delivery_fee:.2f}',
            f'task-earning-{task_id}', task_id, now,
        ),
    )
    cursor.execute(
        f'''
        INSERT INTO wallet_transactions
            (wallet_id, user_id, type, amount, balance_after, description, reference_id, task_id, created_at)
        VALUES ({PH}, {PH}, 'deduction', {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''',
        (
            partner_wallet['id'], partner_id, -commission, new_partner_bal,
            f'Platform commission ({round(comm_rate * 100)}%): ₹{commission:.2f}',
            f'task-commission-{task_id}', task_id, now,
        ),
    )

    platform_income = round(commission + poster_fee, 2)
    platform_wallet = s.get_or_create_wallet('1', wallet_role='poster')
    plat_bal = float(platform_wallet.get('balance') or 0)
    plat_after_comm = round(plat_bal + commission, 2)
    new_plat_bal = round(plat_bal + platform_income, 2)
    cursor.execute(
        f'''
        UPDATE wallets
        SET balance = {PH}, total_earned = COALESCE(total_earned, 0) + {PH}, updated_at = {PH}
        WHERE id = {PH}
        ''',
        (new_plat_bal, platform_income, now, platform_wallet['id']),
    )
    cursor.execute(
        f'''
        INSERT INTO wallet_transactions
            (wallet_id, user_id, type, amount, balance_after, description, reference_id, task_id, created_at)
        VALUES ({PH}, '1', 'commission', {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''',
        (
            platform_wallet['id'], commission, plat_after_comm,
            f'Delivery partner commission ({round(comm_rate * 100)}%) from task #{task_id}: ₹{commission:.2f}',
            f'task-commission-{task_id}', task_id, now,
        ),
    )
    if poster_fee > 0:
        cursor.execute(
            f'''
            INSERT INTO wallet_transactions
                (wallet_id, user_id, type, amount, balance_after, description, reference_id, task_id, created_at)
            VALUES ({PH}, '1', 'commission', {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''',
            (
                platform_wallet['id'], poster_fee, new_plat_bal,
                f'Poster platform fee & GST (Flat ₹{poster_fee:.0f}) from task #{task_id}: ₹{poster_fee:.2f}',
                f'task-poster-fee-{task_id}', task_id, now,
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
        (now, now, task_id),
    )
    cursor.execute(
        f"UPDATE store_orders SET status = 'delivered', updated_at = {PH} WHERE task_id = {PH}",
        (now, task_id),
    )
    if escrow.get('poster_id'):
        cursor.execute(
            f'''
            DELETE FROM notifications
            WHERE task_id = {PH} AND user_id = {PH}
              AND notification_type IN ('task_completed', 'verify_and_pay', 'delivery_proof_uploaded')
            ''',
            (task_id, str(escrow['poster_id'])),
        )
    cursor.execute(
        f'''
        INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
        VALUES ({PH}, {PH}, 'payment_released', {PH}, {PH}, 'unread', {PH}, {PH})
        ''',
        (
            partner_id,
            task_id,
            'Delivery Payment Received! 💸',
            f'Poster verified delivery for Task #{task_id}. ₹{partner_net:.2f} (after {round(comm_rate * 100)}% platform fee) credited to your wallet!',
            json.dumps({
                'type': 'payment_released',
                'taskId': task_id,
                'amount': partner_net,
                'deliveryFee': delivery_fee,
                'commission': commission,
                'commissionPct': round(comm_rate * 100),
                'posterFee': poster_fee,
                'partnerNewBalance': new_partner_bal,
            }),
            now,
        ),
    )
    return {
        'partnerNet': partner_net,
        'commission': commission,
        'deliveryFee': delivery_fee,
        'posterFee': poster_fee,
        'itemsAmount': float(escrow.get('items_amount') or 0),
        'totalPaid': float(escrow.get('total_paid') or 0),
        'partnerNewBalance': new_partner_bal,
        'partnerId': partner_id,
        'storeId': escrow.get('store_id'),
    }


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

    if res.get('storeId'):
        _emit_store_order_event(int(task_id), int(res['storeId']), {'taskId': task_id, 'status': 'delivered'})
    s.send_fcm_to_user(
        res['partnerId'],
        'Delivery Payment Received! 💸',
        f'Poster confirmed delivery for Task #{task_id}. ₹{res["partnerNet"]:.2f} (after 12% fee) credited!',
        data={'type': 'payment_released', 'taskId': str(task_id), 'amount': str(res['partnerNet'])},
        channel='workmate4u_payment',
        app_type='partner',
    )
    return jsonify({'success': True, **res})


@partner_bp.route('/api/partner/delivery/<int:task_id>/reached-pickup', methods=['POST'])
def mark_delivery_reached_pickup(task_id):
    """Delivery Partner marks arrival at pickup location -> unlocks Pickup OTP for Poster & Partner."""
    s = _srv()
    return s.require_auth(s.require_app('partner')(_mark_delivery_reached_pickup))(task_id)


def _mark_delivery_reached_pickup(task_id):
    s = _srv()
    PH = s.PH
    now = _now_iso()
    try:
        with s.get_db() as (cursor, conn):
            ensure_store_order_milestone_cols(cursor, conn)
            cursor.execute(f'SELECT id, posted_by, accepted_by, title, delivery_otp FROM tasks WHERE id = {PH}', (task_id,))
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            task = s.dict_from_row(row)
            if str(task.get('accepted_by') or '') != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only the assigned Delivery Partner can mark pickup arrival.'}), 403

            delivery_otp = str(task.get('delivery_otp') or '').strip()
            if not delivery_otp:
                delivery_otp = generate_unique_pickup_otp(cursor)
            cursor.execute(
                f'UPDATE tasks SET reached_store_at = COALESCE(reached_store_at, {PH}), delivery_otp = COALESCE(NULLIF(delivery_otp, \'\'), {PH}) WHERE id = {PH}',
                (now, delivery_otp, task_id),
            )
            conn.commit()
    except Exception as exc:
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Could not mark pickup arrival: {exc}'}), 500

    try:
        s.socketio.emit('store_order_updated', {'taskId': task_id, 'status': 'reached_pickup'}, room=f'task_{task_id}')
    except Exception:
        pass
    if task.get('posted_by'):
        s.send_fcm_to_user(
            task['posted_by'],
            'Partner Reached Pick Up Location! 📍',
            f'Your Delivery Partner reached the pickup location for "{task.get("title") or "your task"}". Share your Pickup OTP to unlock drop location.',
            data={'type': 'delivery_reached_pickup', 'taskId': str(task_id)},
            channel='workmate4u_main',
            app_type='poster',
        )
    return jsonify({'success': True, 'reachedStoreAt': now, 'deliveryOtpReady': True})


@partner_bp.route('/api/partner/delivery/<int:task_id>/reached-delivery', methods=['POST'])
def mark_delivery_reached_location(task_id):
    """Delivery Partner marks arrival at the customer's delivery location."""
    s = _srv()
    return s.require_auth(s.require_app('partner')(_mark_delivery_reached_location))(task_id)


def _mark_delivery_reached_location(task_id):
    s = _srv()
    PH = s.PH
    now = _now_iso()
    try:
        with s.get_db() as (cursor, conn):
            ensure_store_order_milestone_cols(cursor, conn)
            cursor.execute(f'SELECT id, posted_by, accepted_by, title FROM tasks WHERE id = {PH}', (task_id,))
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            task = s.dict_from_row(row)
            if str(task.get('accepted_by') or '') != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only the assigned Delivery Partner can mark arrival.'}), 403

            cursor.execute(
                f'UPDATE tasks SET reached_delivery_at = COALESCE(reached_delivery_at, {PH}) WHERE id = {PH}',
                (now, task_id),
            )
            cursor.execute(
                f'UPDATE store_orders SET reached_delivery_at = COALESCE(reached_delivery_at, {PH}), updated_at = {PH} WHERE task_id = {PH}',
                (now, now, task_id),
            )
            conn.commit()
    except Exception as exc:
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Could not mark delivery arrival: {exc}'}), 500

    if task.get('posted_by'):
        s.send_fcm_to_user(
            task['posted_by'],
            'Delivery Partner Arrived! 📍',
            f'Your Delivery Partner has reached the delivery location for "{task.get("title") or "your order"}".',
            data={'type': 'delivery_reached_location', 'taskId': str(task_id)},
            channel='workmate4u_main',
            app_type='poster',
        )
    return jsonify({'success': True, 'reachedDeliveryAt': now})


@partner_bp.route('/api/poster/tasks/<int:task_id>/verify-proof-otp', methods=['POST'])
def poster_verify_proof_generate_otp(task_id):
    """Poster verifies submitted proof photo and generates a 4-digit Delivery OTP."""
    s = _srv()
    return s.require_auth(s.require_app('poster')(_poster_verify_proof_generate_otp))(task_id)


def _poster_verify_proof_generate_otp(task_id):
    s = _srv()
    PH = s.PH
    now = _now_iso()
    try:
        with s.get_db() as (cursor, conn):
            ensure_store_order_milestone_cols(cursor, conn)
            cursor.execute(f'SELECT id, posted_by, accepted_by, title, delivery_otp FROM tasks WHERE id = {PH}', (task_id,))
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            task = s.dict_from_row(row)
            if str(task.get('posted_by') or '') != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only the Poster can verify proof and generate Delivery OTP.'}), 403

            delivery_otp = str(task.get('delivery_otp') or '').strip()
            if not delivery_otp:
                delivery_otp = generate_unique_pickup_otp(cursor)
                cursor.execute(
                    f'UPDATE tasks SET delivery_otp = {PH} WHERE id = {PH}',
                    (delivery_otp, task_id),
                )
                cursor.execute(
                    f'UPDATE store_orders SET delivery_otp = {PH}, updated_at = {PH} WHERE task_id = {PH}',
                    (delivery_otp, now, task_id),
                )
                conn.commit()
    except Exception as exc:
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Could not generate Delivery OTP: {exc}'}), 500

    if task.get('accepted_by'):
        s.send_fcm_to_user(
            task['accepted_by'],
            'Proof Verified! Enter Delivery OTP 🔐',
            f'Poster verified your proof for Task #{task_id}. Ask Poster for the 4-digit Delivery OTP to complete & receive payout.',
            data={'type': 'delivery_otp_ready', 'taskId': str(task_id)},
            channel='workmate4u_main',
            app_type='partner',
        )
    return jsonify({'success': True, 'deliveryOtp': delivery_otp})


@partner_bp.route('/api/partner/delivery/<int:task_id>/verify-delivery-otp', methods=['POST'])
def verify_delivery_completion_otp(task_id):
    """Delivery Partner enters Poster's 4-digit Delivery OTP -> completes task & settles 88% net payout / 12% commission."""
    s = _srv()
    return s.require_auth(s.require_app('partner')(_verify_delivery_completion_otp))(task_id)


def _verify_delivery_completion_otp(task_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    otp = (data.get('deliveryOtp') or data.get('delivery_otp') or data.get('otp') or '').strip()
    now = _now_iso()
    if not otp or len(otp) != 4:
        return jsonify({'success': False, 'message': 'Please enter the 4-digit Delivery OTP from the Poster.'}), 400

    try:
        with s.get_db() as (cursor, conn):
            ensure_store_order_milestone_cols(cursor, conn)
            cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
            t_row = cursor.fetchone()
            if not t_row:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            task = s.dict_from_row(t_row)
            if str(task.get('accepted_by') or '') != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only the assigned Delivery Partner can complete this delivery.'}), 403

            expected_otp = str(task.get('delivery_otp') or '').strip()
            if not expected_otp:
                cursor.execute(f'SELECT delivery_otp FROM store_orders WHERE task_id = {PH} LIMIT 1', (task_id,))
                so_r = cursor.fetchone()
                if so_r:
                    expected_otp = str(s.dict_from_row(so_r).get('delivery_otp') or '').strip()
            if not expected_otp:
                return jsonify({'success': False, 'message': 'Poster has not verified your proof photo yet. Wait for Poster to generate Delivery OTP.'}), 409
            if otp != expected_otp:
                return jsonify({'success': False, 'message': 'Invalid 4-digit Delivery OTP. Please check with Poster.'}), 400

            cursor.execute(
                f'UPDATE tasks SET delivery_otp_verified_at = COALESCE(delivery_otp_verified_at, {PH}) WHERE id = {PH}',
                (now, task_id),
            )
            cursor.execute(
                f'UPDATE store_orders SET delivery_otp_verified_at = COALESCE(delivery_otp_verified_at, {PH}), updated_at = {PH} WHERE task_id = {PH}',
                (now, now, task_id),
            )

            cursor.execute(f'SELECT * FROM task_escrow WHERE task_id = {PH} FOR UPDATE', (task_id,))
            escrow_row = cursor.fetchone()
            _task_cat = str(task.get('category') or '').strip().lower()
            _is_store_order_task = (task.get('order_type') == 'store_delivery') or bool(escrow_row)
            if not _is_store_order_task and _task_cat in ('delivery', 'transport', 'moving', 'pickup'):
                conn.commit()
                if task.get('posted_by'):
                    s.send_fcm_to_user(
                        task['posted_by'],
                        'Pickup OTP Verified! 📦',
                        f'Delivery Partner verified your Pickup OTP for Task #{task_id} and is heading to the drop location.',
                        data={'type': 'pickup_otp_verified', 'taskId': str(task_id)},
                        channel='workmate4u_main',
                        app_type='poster',
                    )
                return jsonify({
                    'success': True,
                    'pickupOtpVerified': True,
                    'deliveryOtpVerifiedAt': now,
                    'message': 'Pickup OTP verified! Drop location unlocked.',
                })

            partner_net = 0.0
            commission = 0.0
            store_id = None
            if escrow_row:
                escrow = s.dict_from_row(escrow_row)
                store_id = escrow.get('store_id')
                if escrow.get('delivery_status') == 'held':
                    res = _release_delivery_escrow_locked(cursor, escrow, now)
                    partner_net = float(res['partnerNet'])
                    commission = float(res['commission'])
                else:
                    delivery_fee = float(escrow.get('delivery_fee') or 0)
                    commission = round(delivery_fee * GROCERY_PARTNER_COMMISSION_RATE, 2)
                    partner_net = round(delivery_fee - commission, 2)
            else:
                gross = float(task.get('price') or 0) + float(task.get('service_charge') or 0)
                _task_cat = str(task.get('category') or '').strip().lower()
                _eff_comm_rate = GROCERY_PARTNER_COMMISSION_RATE if _task_cat in ('grocery', 'groceries', 'shopping') else PARTNER_COMMISSION_RATE
                commission = round(gross * _eff_comm_rate, 2)
                partner_net = round(gross - commission, 2)
                partner_id = str(request.user_id)
                partner_wallet = s.get_or_create_wallet(partner_id, wallet_role='partner')
                new_partner_bal = round(float(partner_wallet['balance']) + partner_net, 2)
                cursor.execute(
                    f'UPDATE wallets SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH} WHERE id = {PH}',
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
                        f'Delivery payout for Task #{task_id} (₹{gross:.2f} - {round(_eff_comm_rate * 100)}% commission ₹{commission:.2f})',
                        task_id, now,
                    ),
                )
                platform_wallet = s.get_or_create_wallet('1', wallet_role='poster')
                new_plat_bal = round(float(platform_wallet['balance']) + commission, 2)
                cursor.execute(
                    f'UPDATE wallets SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH} WHERE id = {PH}',
                    (new_plat_bal, commission, now, platform_wallet['id']),
                )
                cursor.execute(
                    f'''
                    INSERT INTO wallet_transactions
                        (wallet_id, user_id, type, amount, balance_after, description, task_id, created_at)
                    VALUES ({PH}, '1', 'commission', {PH}, {PH}, {PH}, {PH}, {PH})
                    ''',
                    (
                        platform_wallet['id'], commission, new_plat_bal,
                        f'12% delivery commission (₹{commission:.2f}) for Task #{task_id}',
                        task_id, now,
                    ),
                )
                cursor.execute(
                    f"UPDATE tasks SET status = 'paid', verified_at = COALESCE(verified_at, {PH}), payment_released_at = {PH}, completed_at = COALESCE(completed_at, {PH}) WHERE id = {PH}",
                    (now, now, now, task_id),
                )
            conn.commit()
    except Exception as exc:
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Could not complete delivery: {exc}'}), 500

    if store_id:
        _emit_store_order_event(int(task_id), int(store_id), {'taskId': task_id, 'status': 'delivered'})
    if task.get('posted_by'):
        s.send_fcm_to_user(
            task['posted_by'],
            'Order Delivered & Completed! 🎉',
            f'Delivery Partner confirmed your Delivery OTP for Task #{task_id}. Task completed!',
            data={'type': 'task_final_completed_poster', 'taskId': str(task_id)},
            channel='workmate4u_main',
            app_type='poster',
        )
    s.send_fcm_to_user(
        str(request.user_id),
        'Delivery Completed & Paid! 💸',
        f'₹{partner_net:.2f} credited (12% platform fee ₹{commission:.2f} deducted) for Task #{task_id}.',
        data={'type': 'payment_released', 'taskId': str(task_id), 'amount': str(partner_net)},
        channel='workmate4u_payment',
        app_type='partner',
    )
    return jsonify({
        'success': True,
        'status': 'paid',
        'partnerNet': partner_net,
        'commission': commission,
    })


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
    # store_orders.offer_expires_at is TIMESTAMP WITHOUT TIME ZONE storing UTC values
    now_naive_utc = _utc_now().replace(tzinfo=None)
    try:
        with s.get_db() as (cursor, conn):
            cursor.execute(
                f'''
                SELECT * FROM store_orders
                WHERE status = 'pending_store_acceptance' AND offer_expires_at <= {PH}
                FOR UPDATE SKIP LOCKED
                ''',
                (now_naive_utc,),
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


# ==========================================================
# STORE PARTNER SUBSCRIPTION (30d FREE TRIAL + 7d GRACE + 2 PLANS)
# ==========================================================

STORE_TRIAL_DAYS = 90
STORE_GRACE_DAYS = 7
STORE_REMINDER_DAYS = 7
STORE_GST_RATE = 18.0

# ONLY TWO PLANS: Monthly (₹99 + 18% GST) & Yearly (₹49/mo + 18% GST = ₹693.84)
STORE_SUBSCRIPTION_PLANS = {
    'monthly': {
        'code': 'monthly',
        'name': 'Monthly Plan',
        'monthlyDisplayPrice': 99.0,
        'baseAmount': 99.0,
        'gstRate': 18.0,
        'gstAmount': 17.82,
        'totalAmount': 116.82,
        'amountPaise': 11682,
        'durationDays': 30,
        'billingLabel': '₹99/month + 18% GST',
        'badge': None,
    },
    'yearly': {
        'code': 'yearly',
        'name': 'Yearly Plan',
        'monthlyDisplayPrice': 49.0,
        'baseAmount': 588.0,
        'gstRate': 18.0,
        'gstAmount': 105.84,
        'totalAmount': 693.84,
        'amountPaise': 69384,
        'durationDays': 365,
        'billingLabel': '₹49/month + 18% GST (billed yearly)',
        'badge': 'BEST VALUE • SAVE 50%',
    },
}

_store_sub_schema_ready = False


def _ensure_store_subscription_schema(cursor, conn):
    global _store_sub_schema_ready
    if _store_sub_schema_ready:
        return
    alters = [
        "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS trial_started_at TEXT",
        "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS trial_ends_at TEXT",
        "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS grace_ends_at TEXT",
        "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS subscription_plan VARCHAR(20) DEFAULT 'trial'",
        "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS subscription_status VARCHAR(24) DEFAULT 'trial'",
        "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS subscription_started_at TEXT",
        "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS subscription_expires_at TEXT",
        "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS subscription_locked_at TEXT",
    ]
    for stmt in alters:
        try:
            cursor.execute(stmt)
            conn.commit()
        except Exception:
            try:
                conn.rollback()
            except Exception:
                pass
    try:
        cursor.execute(
            '''
            CREATE TABLE IF NOT EXISTS store_subscription_payments (
                id SERIAL PRIMARY KEY,
                store_id INTEGER NOT NULL,
                owner_partner_id VARCHAR(100) NOT NULL,
                plan_code VARCHAR(20) NOT NULL,
                plan_name VARCHAR(60) NOT NULL,
                base_amount DECIMAL(10,2) NOT NULL,
                gst_rate DECIMAL(5,2) DEFAULT 18.00,
                gst_amount DECIMAL(10,2) NOT NULL,
                total_amount DECIMAL(10,2) NOT NULL,
                duration_days INTEGER NOT NULL,
                razorpay_order_id VARCHAR(120),
                razorpay_payment_id VARCHAR(120),
                razorpay_signature TEXT,
                status VARCHAR(24) DEFAULT 'paid',
                period_start TEXT,
                period_end TEXT,
                created_at TEXT
            )
            '''
        )
        conn.commit()
    except Exception:
        try:
            conn.rollback()
        except Exception:
            pass
    _store_sub_schema_ready = True


def _parse_iso_dt(raw):
    if not raw:
        return None
    if isinstance(raw, datetime.datetime):
        return raw if raw.tzinfo else raw.replace(tzinfo=datetime.timezone.utc)
    try:
        s_val = str(raw).strip().replace('Z', '+00:00')
        dt = datetime.datetime.fromisoformat(s_val)
        return dt if dt.tzinfo else dt.replace(tzinfo=datetime.timezone.utc)
    except Exception:
        return None


def _compute_store_subscription_state(store: dict, cursor=None) -> dict:
    """Compute live trial / grace_period / active / locked state for a partner store."""
    now_dt = datetime.datetime.now(datetime.timezone.utc)
    created_dt = _parse_iso_dt(store.get('created_at')) or now_dt
    trial_start_dt = _parse_iso_dt(store.get('trial_started_at')) or created_dt
    trial_end_dt = _parse_iso_dt(store.get('trial_ends_at')) or (trial_start_dt + datetime.timedelta(days=STORE_TRIAL_DAYS))
    grace_end_dt = _parse_iso_dt(store.get('grace_ends_at')) or (trial_end_dt + datetime.timedelta(days=STORE_GRACE_DAYS))
    sub_exp_dt = _parse_iso_dt(store.get('subscription_expires_at'))
    plan = (store.get('subscription_plan') or 'trial').strip().lower()
    db_status = (store.get('subscription_status') or '').strip().lower()

    plan_grace_end_dt = (sub_exp_dt + datetime.timedelta(days=STORE_GRACE_DAYS)) if sub_exp_dt else None

    if db_status == 'locked' and not (sub_exp_dt and sub_exp_dt > now_dt):
        # Respect explicit admin lock if no active paid plan covers now
        is_manual_lock = bool(store.get('subscription_locked_at')) and (
            now_dt <= grace_end_dt or (plan_grace_end_dt is not None and now_dt <= plan_grace_end_dt)
        )
    else:
        is_manual_lock = False

    if sub_exp_dt and sub_exp_dt > now_dt and plan in ('monthly', 'yearly'):
        status = 'active'
        is_locked = False
        can_dismiss = True
        days_left_plan = max(0, (sub_exp_dt - now_dt).days + (1 if (sub_exp_dt - now_dt).seconds > 0 else 0))
        show_popup = days_left_plan <= STORE_REMINDER_DAYS
        days_left_trial = 0
        days_left_grace = 0
    elif is_manual_lock:
        status = 'locked'
        is_locked = True
        show_popup = True
        can_dismiss = False
        days_left_plan = 0
        days_left_trial = 0
        days_left_grace = 0
    elif plan_grace_end_dt and now_dt <= plan_grace_end_dt and plan in ('monthly', 'yearly'):
        status = 'grace_period'
        is_locked = False
        show_popup = True
        can_dismiss = True
        days_left_trial = 0
        days_left_grace = max(0, (plan_grace_end_dt - now_dt).days + (1 if (plan_grace_end_dt - now_dt).seconds > 0 else 0))
        days_left_plan = 0
    elif now_dt <= trial_end_dt:
        status = 'trial'
        is_locked = False
        can_dismiss = True
        days_left_trial = max(0, (trial_end_dt - now_dt).days + (1 if (trial_end_dt - now_dt).seconds > 0 else 0))
        show_popup = days_left_trial <= STORE_REMINDER_DAYS
        days_left_grace = STORE_GRACE_DAYS
        days_left_plan = 0
    elif now_dt <= grace_end_dt:
        status = 'grace_period'
        is_locked = False
        show_popup = True
        can_dismiss = True
        days_left_trial = 0
        days_left_grace = max(0, (grace_end_dt - now_dt).days + (1 if (grace_end_dt - now_dt).seconds > 0 else 0))
        days_left_plan = 0
    else:
        status = 'locked'
        is_locked = True
        show_popup = True
        can_dismiss = False
        days_left_trial = 0
        days_left_grace = 0
        days_left_plan = 0

    return {
        'status': status,
        'plan': plan,
        'isLocked': is_locked,
        'showPopup': show_popup,
        'canDismissPopup': can_dismiss,
        'trialStartedAt': trial_start_dt.isoformat(),
        'trialEndsAt': trial_end_dt.isoformat(),
        'graceEndsAt': grace_end_dt.isoformat(),
        'subscriptionExpiresAt': sub_exp_dt.isoformat() if sub_exp_dt else None,
        'daysLeftInTrial': days_left_trial,
        'daysLeftInGrace': days_left_grace,
        'daysLeftInPlan': days_left_plan,
        'plans': [STORE_SUBSCRIPTION_PLANS['monthly'], STORE_SUBSCRIPTION_PLANS['yearly']],
    }


@partner_bp.route('/api/partner/stores/<int:store_id>/subscription', methods=['GET'])
def get_store_subscription(store_id):
    s = _srv()
    return s.require_auth(s.require_app('partner')(_get_store_subscription))(store_id)


def _get_store_subscription(store_id):
    s = _srv()
    PH = s.PH
    with s.get_db() as (cursor, conn):
        _ensure_store_subscription_schema(cursor, conn)
        cursor.execute(
            f'SELECT * FROM partner_stores WHERE id = {PH} AND owner_partner_id = {PH}',
            (store_id, str(request.user_id)),
        )
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Store not found'}), 404
        store = s.dict_from_row(row)
        sub = _compute_store_subscription_state(store, cursor=cursor)
        cursor.execute(
            f'''
            SELECT id, plan_code, plan_name, base_amount, gst_rate, gst_amount, total_amount,
                   duration_days, razorpay_payment_id, status, period_start, period_end, created_at
            FROM store_subscription_payments
            WHERE store_id = {PH}
            ORDER BY id DESC
            LIMIT 20
            ''',
            (store_id,),
        )
        history = [
            _coerce_numeric_dict(
                s.dict_from_row(r),
                float_keys=('base_amount', 'gst_rate', 'gst_amount', 'total_amount'),
                int_keys=('id', 'duration_days'),
            )
            for r in cursor.fetchall()
        ]
    return jsonify({'success': True, 'subscription': sub, 'payments': history})


@partner_bp.route('/api/partner/stores/<int:store_id>/subscription/create-razorpay-order', methods=['POST'])
def create_store_subscription_order(store_id):
    s = _srv()
    return s.require_auth(s.require_app('partner')(_create_store_subscription_order))(store_id)


def _create_store_subscription_order(store_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    plan_code = str(data.get('planCode') or data.get('plan_code') or '').strip().lower()
    if plan_code not in STORE_SUBSCRIPTION_PLANS:
        return jsonify({'success': False, 'message': 'Invalid planCode. Choose monthly or yearly.'}), 400
    plan = STORE_SUBSCRIPTION_PLANS[plan_code]

    with s.get_db() as (cursor, conn):
        _ensure_store_subscription_schema(cursor, conn)
        cursor.execute(
            f'SELECT id, store_name FROM partner_stores WHERE id = {PH} AND owner_partner_id = {PH}',
            (store_id, str(request.user_id)),
        )
        st_row = cursor.fetchone()
        if not st_row:
            return jsonify({'success': False, 'message': 'Store not found'}), 404

    client, rzp_key = s.get_razorpay_client_and_key()
    if not client or not rzp_key:
        return jsonify({'success': False, 'message': 'Razorpay gateway is not configured on server.'}), 503

    rzp_order = client.order.create({
        'amount': plan['amountPaise'],
        'currency': 'INR',
        'receipt': f'wm_sub_{store_id}_{plan_code}_{int(time.time())}',
        'payment_capture': 1,
        'notes': {
            'store_id': str(store_id),
            'owner_partner_id': str(request.user_id),
            'plan_code': plan_code,
        },
    })
    return jsonify({
        'success': True,
        'razorpayOrderId': rzp_order['id'],
        'razorpayKeyId': rzp_key,
        'amountPaise': plan['amountPaise'],
        'plan': plan,
    })


@partner_bp.route('/api/partner/stores/<int:store_id>/subscription/verify', methods=['POST'])
def verify_store_subscription_payment(store_id):
    s = _srv()
    return s.require_auth(s.require_app('partner')(_verify_store_subscription_payment))(store_id)


def _verify_store_subscription_payment(store_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    plan_code = str(data.get('planCode') or data.get('plan_code') or '').strip().lower()
    rzp_order_id = str(data.get('razorpayOrderId') or '').strip()
    rzp_payment_id = str(data.get('razorpayPaymentId') or '').strip()
    rzp_signature = str(data.get('razorpaySignature') or '').strip()

    if plan_code not in STORE_SUBSCRIPTION_PLANS:
        return jsonify({'success': False, 'message': 'Invalid planCode. Choose monthly or yearly.'}), 400
    if not (rzp_order_id and rzp_payment_id and rzp_signature):
        return jsonify({'success': False, 'message': 'Razorpay payment verification fields are required.'}), 400

    s.get_razorpay_client_and_key()
    if not s.config.RAZORPAY_KEY_SECRET:
        return jsonify({'success': False, 'message': 'Razorpay secret is not configured.'}), 503
    expected_sig = hmac.new(
        s.config.RAZORPAY_KEY_SECRET.encode(),
        f'{rzp_order_id}|{rzp_payment_id}'.encode(),
        hashlib.sha256,
    ).hexdigest()
    if not hmac.compare_digest(expected_sig, rzp_signature):
        return jsonify({'success': False, 'message': 'Invalid Razorpay signature.'}), 400

    plan = STORE_SUBSCRIPTION_PLANS[plan_code]
    now_dt = datetime.datetime.now(datetime.timezone.utc)
    now = now_dt.isoformat()

    with s.get_db() as (cursor, conn):
        _ensure_store_subscription_schema(cursor, conn)
        cursor.execute(
            f'SELECT * FROM partner_stores WHERE id = {PH} AND owner_partner_id = {PH} FOR UPDATE',
            (store_id, str(request.user_id)),
        )
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Store not found'}), 404
        store = s.dict_from_row(row)

        # Idempotency check
        cursor.execute(
            f'SELECT id FROM store_subscription_payments WHERE razorpay_payment_id = {PH} LIMIT 1',
            (rzp_payment_id,),
        )
        if not cursor.fetchone():
            cur_exp = _parse_iso_dt(store.get('subscription_expires_at'))
            start_dt = cur_exp if (cur_exp and cur_exp > now_dt) else now_dt
            end_dt = start_dt + datetime.timedelta(days=plan['durationDays'])
            period_start = start_dt.isoformat()
            period_end = end_dt.isoformat()

            cursor.execute(
                f'''
                INSERT INTO store_subscription_payments
                    (store_id, owner_partner_id, plan_code, plan_name, base_amount, gst_rate,
                     gst_amount, total_amount, duration_days, razorpay_order_id, razorpay_payment_id,
                     razorpay_signature, status, period_start, period_end, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'paid', {PH}, {PH}, {PH})
                ''',
                (
                    store_id, str(request.user_id), plan['code'], plan['name'],
                    plan['baseAmount'], plan['gstRate'], plan['gstAmount'], plan['totalAmount'],
                    plan['durationDays'], rzp_order_id, rzp_payment_id, rzp_signature,
                    period_start, period_end, now,
                ),
            )
            cursor.execute(
                f'''
                UPDATE partner_stores
                SET subscription_plan = {PH},
                    subscription_status = 'active',
                    subscription_started_at = {PH},
                    subscription_expires_at = {PH},
                    subscription_locked_at = NULL,
                    is_open = TRUE,
                    updated_at = {PH}
                WHERE id = {PH}
                ''',
                (plan['code'], period_start, period_end, now, store_id),
            )

            # Credit Workmate4u platform wallet ('1')
            platform_wallet = s.get_or_create_wallet('1', wallet_role='poster')
            new_plat_bal = round(float(platform_wallet.get('balance') or 0) + plan['totalAmount'], 2)
            cursor.execute(
                f'UPDATE wallets SET balance = {PH}, total_earned = COALESCE(total_earned, 0) + {PH}, updated_at = {PH} WHERE id = {PH}',
                (new_plat_bal, plan['totalAmount'], now, platform_wallet['id']),
            )
            cursor.execute(
                f'''
                INSERT INTO wallet_transactions
                    (wallet_id, user_id, type, amount, balance_after, description, reference_id, created_at)
                VALUES ({PH}, '1', 'subscription', {PH}, {PH}, {PH}, {PH}, {PH})
                ''',
                (
                    platform_wallet['id'], plan['totalAmount'], new_plat_bal,
                    f'Store {plan["name"]} (incl. 18% GST) for Store #{store_id} ({store.get("store_name", "")})',
                    f'store-sub-{rzp_payment_id}', now,
                ),
            )
            conn.commit()

        cursor.execute(f'SELECT * FROM partner_stores WHERE id = {PH}', (store_id,))
        updated_store = s.dict_from_row(cursor.fetchone())
        sub = _compute_store_subscription_state(updated_store, cursor=cursor)
        updated_store['subscription'] = sub

    return jsonify({'success': True, 'subscription': sub, 'store': updated_store})
