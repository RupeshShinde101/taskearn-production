"""
Workmate4U Onboarding App Blueprint & Partner/Poster Sync Bridge
Connects the internal Workmate4U Onboarding App directly to the live Workmate4u PostgreSQL DB
and keeps Partner App & Poster App onboarding workflows synchronized in real time.
"""

import base64
import datetime
import functools
import hmac
import json
import math
import os
import re
import uuid
import jwt
from flask import Blueprint, Response, jsonify, request
from werkzeug.security import check_password_hash, generate_password_hash

onboarding_bp = Blueprint('onboarding_bp', __name__)


def _srv():
    import server as s
    return s


def _now_utc():
    return datetime.datetime.now(datetime.timezone.utc)


def _now_naive():
    return datetime.datetime.utcnow()


def _haversine_km(lat1, lon1, lat2, lon2):
    """Great-circle distance in kilometers between two GPS coordinates."""
    try:
        r = 6371.0
        p1, p2 = math.radians(float(lat1)), math.radians(float(lat2))
        dp = math.radians(float(lat2) - float(lat1))
        dl = math.radians(float(lon2) - float(lon1))
        a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
        return round(2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a)), 2)
    except Exception:
        return None


def _assert_case_actor_authorized(cursor, case_id, emp):
    """
    Security guard: prevents an onboarding member from modifying a case
    already accepted/locked by another onboarding member.
    Team Leaders & Super Admins bypass this lock.
    Returns (case_row, error_response_tuple_or_None).
    """
    s = _srv()
    PH = s.PH
    cursor.execute(f'SELECT * FROM onboarding_verification_cases WHERE id = {PH}', (case_id,))
    c_row = s.dict_from_row(cursor.fetchone())
    if not c_row:
        return None, (jsonify({'success': False, 'message': 'Verification case not found'}), 404)

    role = str(emp.get('role') or '').upper()
    if role in ('ONBOARDING_TEAM_LEADER', 'SUPER_ADMIN'):
        return c_row, None

    claimed_by = str(c_row.get('assigned_employee_id') or '').strip()
    emp_code = str(emp.get('employee_id') or '').strip()
    if claimed_by and claimed_by.upper() != emp_code.upper():
        holder_name = c_row.get('assigned_employee_name') or claimed_by
        return c_row, (
            jsonify({
                'success': False,
                'code': 'CASE_ALREADY_ACCEPTED',
                'assigned_employee_id': claimed_by,
                'assigned_employee_name': holder_name,
                'message': f'This request was already accepted by {holder_name}.',
            }),
            403,
        )
    return c_row, None


def _iso(val):
    if val is None:
        return None
    if isinstance(val, datetime.datetime):
        if val.tzinfo is None:
            return val.replace(tzinfo=datetime.timezone.utc).isoformat()
        return val.isoformat()
    return str(val)


def _normalize_category_code(partner_category, partner_subcategory, skills_text=''):
    cat = (partner_category or '').strip().lower()
    sub = (partner_subcategory or '').strip().lower()
    sk = (skills_text or '').strip().lower()
    if cat == 'store':
        return 'STORE_BUSINESS'
    if cat == 'delivery' or 'driver' in sub or 'delivery' in sub or 'driver' in sk:
        return 'DELIVERY_PARTNER'
    if 'electric' in sub or 'electric' in sk:
        return 'ELECTRICIAN'
    if 'plumb' in sub or 'plumb' in sk:
        return 'PLUMBER'
    if 'clean' in sub or 'clean' in sk:
        return 'CLEANING'
    if sub:
        return re.sub(r'[^A-Z0-9]+', '_', sub.upper()).strip('_') or 'SERVICE_PARTNER'
    if cat:
        return re.sub(r'[^A-Z0-9]+', '_', cat.upper()).strip('_') or 'SERVICE_PARTNER'
    return 'SERVICE_PARTNER'


def _pretty_category_name(code):
    mapping = {
        'STORE_BUSINESS': 'Stores & Businesses',
        'DELIVERY_PARTNER': 'Delivery & Driver Partner',
        'ELECTRICIAN': 'Electrician',
        'PLUMBER': 'Plumber',
        'CLEANING': 'Home Cleaning',
        'HOME': 'Home Services',
        'REPAIR': 'Repair & Maintenance',
    }
    return mapping.get(code, code.replace('_', ' ').title())


def _safe_json_loads(raw, default=None):
    if not raw:
        return default
    if isinstance(raw, (dict, list)):
        return raw
    try:
        return json.loads(raw)
    except Exception:
        return default


def _verify_employee_password(stored_secret, candidate_password):
    """Verify either pbkdf2/scrypt hash or temporary plaintext password from WorkmateAdmin."""
    if not stored_secret or not candidate_password:
        return False
    s = str(stored_secret)
    if s.startswith(('pbkdf2:', 'scrypt:')):
        try:
            return check_password_hash(s, candidate_password)
        except Exception:
            return False
    return hmac.compare_digest(s, candidate_password)


def _map_workspace_role(raw_role):
    r = str(raw_role or '').strip().lower()
    if r in ('super_admin', 'admin'):
        return 'SUPER_ADMIN'
    if r in ('onboarding_lead', 'onboarding_team_leader', 'team_leader'):
        return 'ONBOARDING_TEAM_LEADER'
    if r in ('office_agent', 'office_verification_agent', 'kyc_reviewer'):
        return 'OFFICE_VERIFICATION_AGENT'
    return 'FIELD_VERIFICATION_AGENT'


def _fetch_roster_area(cursor, emp_code=None, email=None):
    """Reads live assigned_regions & assigned_pincodes from WorkmateAdmin's onboarding_team_roster."""
    s = _srv()
    PH = s.PH
    try:
        if PH == '%s':
            cursor.execute('SAVEPOINT sp_roster_area')
        cursor.execute(
            f'''SELECT assigned_regions, assigned_pincodes, team_name, designation
                FROM onboarding_team_roster
                WHERE (UPPER(emp_code) = UPPER({PH}) AND {PH} != '')
                   OR (LOWER(COALESCE(email, '')) = LOWER({PH}) AND {PH} != '')
                LIMIT 1''',
            (emp_code or '', emp_code or '', email or '', email or ''),
        )
        row = s.dict_from_row(cursor.fetchone())
        if PH == '%s':
            cursor.execute('RELEASE SAVEPOINT sp_roster_area')
        return row or {}
    except Exception:
        if PH == '%s':
            try:
                cursor.execute('ROLLBACK TO SAVEPOINT sp_roster_area')
            except Exception:
                pass
        return {}


def _load_employee_record(cursor, identifier=None, employee_db_id=None, source=None):
    """
    Loads an employee from either `employees` (WorkmateAdmin HR/Workspace table)
    or `onboarding_employees`, enriched with live area assignment from `onboarding_team_roster`.
    """
    s = _srv()
    PH = s.PH

    def _from_admin_employees():
        try:
            if PH == '%s':
                cursor.execute('SAVEPOINT sp_admin_emp')
            if employee_db_id is not None:
                cursor.execute(
                    f'''SELECT id, emp_id, name, email, phone, department, designation,
                               staff_username, app_uid, staff_password, workspace_role,
                               COALESCE(must_change_password, TRUE) AS must_change_password,
                               COALESCE(status, 'Active') AS status, created_at
                        FROM employees
                        WHERE CAST(id AS VARCHAR) = {PH} OR UPPER(emp_id) = UPPER({PH})
                        LIMIT 1''',
                    (str(employee_db_id), str(employee_db_id)),
                )
            else:
                cursor.execute(
                    f'''SELECT id, emp_id, name, email, phone, department, designation,
                               staff_username, app_uid, staff_password, workspace_role,
                               COALESCE(must_change_password, TRUE) AS must_change_password,
                               COALESCE(status, 'Active') AS status, created_at
                        FROM employees
                        WHERE LOWER(COALESCE(staff_username, '')) = LOWER({PH})
                           OR LOWER(COALESCE(app_uid, '')) = LOWER({PH})
                           OR LOWER(COALESCE(emp_id, '')) = LOWER({PH})
                           OR LOWER(COALESCE(email, '')) = LOWER({PH})
                           OR COALESCE(phone, '') = {PH}
                        ORDER BY id DESC LIMIT 1''',
                    (identifier, identifier, identifier, identifier, identifier),
                )
            row = s.dict_from_row(cursor.fetchone())
            if PH == '%s':
                cursor.execute('RELEASE SAVEPOINT sp_admin_emp')
            if not row:
                return None
            emp_code = str(row.get('emp_id') or row.get('app_uid') or row.get('id'))
            roster = _fetch_roster_area(cursor, emp_code=emp_code, email=row.get('email'))
            regions = (roster.get('assigned_regions') or '').strip()
            pincodes = (roster.get('assigned_pincodes') or '').strip()
            return {
                'id': str(row['id']),
                'employee_id': emp_code,
                'full_name': str(row.get('name') or 'Employee'),
                'official_email': str(row.get('email') or row.get('staff_username') or ''),
                'mobile_number': str(row.get('phone') or ''),
                'password_hash': row.get('staff_password') or '',
                'designation': str(roster.get('designation') or row.get('designation') or 'Field Verification Executive'),
                'role': _map_workspace_role(row.get('workspace_role')),
                'assigned_team': str(roster.get('team_name') or row.get('department') or 'Partner Onboarding Ops'),
                'reporting_manager': 'Onboarding Team Lead',
                'assigned_region': regions or 'Unassigned',
                'assigned_pincodes': pincodes,
                'employment_start_date': row.get('created_at'),
                'account_status': 'ACTIVE' if str(row.get('status') or 'Active').lower() != 'inactive' else 'INACTIVE',
                'must_change_password': bool(row.get('must_change_password', True)),
                'device_verified': True,
                '_source': 'employees',
            }
        except Exception:
            if PH == '%s':
                try:
                    cursor.execute('ROLLBACK TO SAVEPOINT sp_admin_emp')
                except Exception:
                    pass
            return None

    def _from_onboarding_employees():
        if employee_db_id is not None:
            cursor.execute(
                f'SELECT * FROM onboarding_employees WHERE id = {PH} LIMIT 1',
                (str(employee_db_id),),
            )
        else:
            cursor.execute(
                f'''SELECT * FROM onboarding_employees
                    WHERE LOWER(employee_id) = LOWER({PH})
                       OR LOWER(official_email) = LOWER({PH})
                       OR mobile_number = {PH}
                    LIMIT 1''',
                (identifier, identifier, identifier),
            )
        row = s.dict_from_row(cursor.fetchone())
        if not row:
            return None
        roster = _fetch_roster_area(cursor, emp_code=row.get('employee_id'), email=row.get('official_email'))
        if roster.get('assigned_regions'):
            row['assigned_region'] = roster['assigned_regions']
        row['assigned_pincodes'] = roster.get('assigned_pincodes') or ''
        row['_source'] = 'onboarding_employees'
        return row

    if source == 'employees':
        return _from_admin_employees() or _from_onboarding_employees()
    if source == 'onboarding_employees':
        return _from_onboarding_employees() or _from_admin_employees()
    return _from_admin_employees() or _from_onboarding_employees()


def _issue_employee_token(emp_row):
    s = _srv()
    payload = {
        'employee_db_id': str(emp_row['id']),
        'employee_id': str(emp_row['employee_id']),
        'role': str(emp_row['role']),
        'source': str(emp_row.get('_source') or 'onboarding_employees'),
        'type': 'onboarding_employee',
        'exp': _now_utc() + datetime.timedelta(days=14),
    }
    return jwt.encode(payload, s.app.config['SECRET_KEY'], algorithm='HS256')


def require_onboarding_employee(f):
    @functools.wraps(f)
    def decorated(*args, **kwargs):
        s = _srv()
        auth_header = request.headers.get('Authorization', '')
        if not auth_header.startswith('Bearer '):
            return jsonify({'success': False, 'message': 'Authentication required'}), 401
        token = auth_header.split(' ', 1)[1].strip()
        try:
            payload = jwt.decode(token, s.app.config['SECRET_KEY'], algorithms=['HS256'])
            if payload.get('type') != 'onboarding_employee':
                return jsonify({'success': False, 'message': 'Invalid onboarding employee token'}), 401
        except jwt.ExpiredSignatureError:
            return jsonify({'success': False, 'message': 'Session expired. Please sign in again.'}), 401
        except Exception:
            return jsonify({'success': False, 'message': 'Invalid authentication token'}), 401

        with s.get_db() as (cursor, _):
            emp = _load_employee_record(
                cursor,
                employee_db_id=payload.get('employee_db_id'),
                source=payload.get('source'),
            )
            if not emp or str(emp.get('account_status', 'ACTIVE')).upper() != 'ACTIVE':
                return jsonify({'success': False, 'message': 'Employee account is inactive or not found'}), 401
        request.onboarding_employee = emp
        return f(*args, **kwargs)
    return decorated


def _employee_to_json(emp):
    return {
        'id': str(emp['id']),
        'employee_id': str(emp['employee_id']),
        'full_name': str(emp['full_name']),
        'official_email': str(emp['official_email']),
        'mobile_number': str(emp.get('mobile_number') or ''),
        'designation': str(emp.get('designation') or 'Verification Executive'),
        'role': str(emp.get('role') or 'FIELD_VERIFICATION_AGENT'),
        'assigned_team': str(emp.get('assigned_team') or 'Partner Onboarding Ops'),
        'reporting_manager': str(emp.get('reporting_manager') or 'Onboarding Team Lead'),
        'assigned_region': str(emp.get('assigned_region') or 'All India'),
        'employment_start_date': _iso(emp.get('employment_start_date')),
        'account_status': str(emp.get('account_status') or 'ACTIVE'),
        'must_change_password': bool(emp.get('must_change_password', False)),
    }


def sync_partner_onboarding_case(partner_id, source_type='partner_onboarding', source_id=None, priority='NORMAL'):
    """
    Creates or updates an onboarding_verification_cases record and its documents
    from the live Workmate4u partner data in `users`, `physical_onboarding_requests`,
    `partner_stores`, and `partner_vehicles`.
    Safe to call from any Partner onboarding endpoint.
    """
    s = _srv()
    PH = s.PH
    uid = str(partner_id)
    now = _now_naive()

    with s.get_db() as (cursor, conn):
        cursor.execute(f'SELECT * FROM users WHERE id = {PH}', (uid,))
        user = s.dict_from_row(cursor.fetchone())
        if not user:
            return None

        cursor.execute(
            f'SELECT * FROM partner_stores WHERE owner_partner_id = {PH} ORDER BY created_at DESC LIMIT 1',
            (uid,),
        )
        store = s.dict_from_row(cursor.fetchone())

        cursor.execute(
            f'SELECT * FROM partner_vehicles WHERE partner_id = {PH} ORDER BY created_at DESC LIMIT 1',
            (uid,),
        )
        vehicle = s.dict_from_row(cursor.fetchone())

        cursor.execute(
            f'SELECT * FROM physical_onboarding_requests WHERE CAST(user_id AS VARCHAR) = {PH} ORDER BY created_at DESC LIMIT 1',
            (uid,),
        )
        phy = s.dict_from_row(cursor.fetchone())

        p_cat = (user.get('partner_category') or (phy or {}).get('partner_category') or '').strip().lower()
        p_sub = (user.get('partner_subcategory') or '').strip().lower()
        cat_code = _normalize_category_code(p_cat, p_sub, (phy or {}).get('skills') or '')
        visit_mode = 'STORE_VISIT' if cat_code == 'STORE_BUSINESS' else 'HOME_VISIT'

        # Determine if there is an existing active case for this partner
        cursor.execute(
            f'''SELECT * FROM onboarding_verification_cases
                WHERE partner_id = {PH}
                  AND status NOT IN ('APPROVED', 'REJECTED')
                ORDER BY created_at DESC LIMIT 1''',
            (uid,),
        )
        existing_case = s.dict_from_row(cursor.fetchone())

        if existing_case:
            case_id = str(existing_case['id'])
            cursor.execute(
                f'''UPDATE onboarding_verification_cases
                    SET source_type = COALESCE({PH}, source_type),
                        source_id = COALESCE({PH}, source_id),
                        visit_mode = {PH},
                        updated_at = {PH}
                    WHERE id = {PH}''',
                (source_type, str(source_id) if source_id else None, visit_mode, now, case_id),
            )
        else:
            case_id = f'case-{uid}-{uuid.uuid4().hex[:6]}'
            case_code = f'WM4U-VER-{uid[-4:] if len(uid) >= 4 else uid}-{uuid.uuid4().hex[:4].upper()}'
            assigned_area = 'All India'
            if store and store.get('address'):
                assigned_area = str(store['address']).split(',')[-1].strip()[:80] or 'All India'
            elif user.get('partner_address'):
                assigned_area = str(user['partner_address']).split(',')[-1].strip()[:80] or 'All India'

            cursor.execute(
                f'''INSERT INTO onboarding_verification_cases
                    (id, case_code, partner_id, source_type, source_id, status, priority, visit_mode,
                     assigned_area, team_name, sla_due_at, assigned_at, created_at, updated_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, 'ASSIGNED', {PH}, {PH},
                            {PH}, 'Partner Onboarding Ops', {PH}, {PH}, {PH}, {PH})''',
                (
                    case_id,
                    case_code,
                    uid,
                    source_type,
                    str(source_id) if source_id else None,
                    priority,
                    visit_mode,
                    assigned_area,
                    now + datetime.timedelta(hours=24),
                    now,
                    now,
                    now,
                ),
            )

        # Upsert verification documents from user / store / vehicle / phy
        docs_to_sync = []
        aadhaar_num = user.get('aadhaar_number') or (phy or {}).get('aadhaar_number') or ''
        aadhaar_front = user.get('aadhaar_front_image') or user.get('kyc_document_image') or (phy or {}).get('aadhaar_front_image') or (phy or {}).get('doc_front_image')
        aadhaar_back = user.get('aadhaar_back_image') or user.get('kyc_document_image_back') or (phy or {}).get('aadhaar_back_image') or (phy or {}).get('doc_back_image')
        if aadhaar_num or aadhaar_front:
            docs_to_sync.append({
                'document_type': 'AADHAAR_REF',
                'document_label': 'Aadhaar Card (Front & Back)',
                'raw_number': aadhaar_num or 'Uploaded',
                'is_mandatory': True,
                'has_file': bool(aadhaar_front or aadhaar_back),
                'file_name': 'aadhaar_card.jpg',
            })

        pan_num = user.get('pan_number') or (phy or {}).get('pan_number') or ''
        pan_front = user.get('pan_front_image') or (phy or {}).get('pan_front_image')
        if pan_num or pan_front:
            docs_to_sync.append({
                'document_type': 'PAN',
                'document_label': 'PAN Card',
                'raw_number': pan_num or 'Uploaded',
                'is_mandatory': True,
                'has_file': bool(pan_front),
                'file_name': 'pan_card.jpg',
            })

        if vehicle:
            docs_to_sync.append({
                'document_type': 'DRIVING_LICENCE',
                'document_label': f"Driving Licence ({vehicle.get('vehicle_type') or 'Vehicle'})",
                'raw_number': vehicle.get('dl_number') or 'Uploaded',
                'is_mandatory': True,
                'has_file': bool(vehicle.get('dl_image')),
                'file_name': 'driving_licence.jpg',
            })
            if vehicle.get('rc_number') or vehicle.get('rc_image'):
                docs_to_sync.append({
                    'document_type': 'VEHICLE_RC',
                    'document_label': 'Vehicle Registration (RC)',
                    'raw_number': vehicle.get('rc_number') or 'Uploaded',
                    'is_mandatory': True,
                    'has_file': bool(vehicle.get('rc_image')),
                    'file_name': 'vehicle_rc.jpg',
                })

        if store:
            docs_to_sync.append({
                'document_type': 'BUSINESS_REG',
                'document_label': f"Store / Shop Registration ({store.get('store_name') or 'Store'})",
                'raw_number': store.get('gst_number') or f"STORE-{store.get('id')}",
                'is_mandatory': True,
                'has_file': bool(store.get('kyc_doc_url') or store.get('store_photo_url')),
                'file_name': 'store_registration.jpg',
            })

        live_selfie = user.get('kyc_live_selfie') or user.get('partner_live_photo') or (phy or {}).get('live_photo') or (store or {}).get('store_owner_photo')
        if live_selfie:
            docs_to_sync.append({
                'document_type': 'LIVE_SELFIE',
                'document_label': 'Partner Live Selfie',
                'raw_number': 'Captured in Partner App',
                'is_mandatory': False,
                'has_file': True,
                'file_name': 'partner_live_selfie.jpg',
            })

        for d in docs_to_sync:
            cursor.execute(
                f'SELECT id FROM onboarding_verification_documents WHERE case_id = {PH} AND document_type = {PH}',
                (case_id, d['document_type']),
            )
            doc_row = cursor.fetchone()
            if doc_row:
                doc_id = str(s.dict_from_row(doc_row)['id'])
                cursor.execute(
                    f'''UPDATE onboarding_verification_documents
                        SET document_label = {PH}, raw_number = {PH},
                            file_url = CASE WHEN {PH} THEN {PH} ELSE file_url END
                        WHERE id = {PH}''',
                    (
                        d['document_label'],
                        d['raw_number'],
                        d['has_file'],
                        f'/api/v1/verifications/{case_id}/documents/{doc_id}/file' if d['has_file'] else None,
                        doc_id,
                    ),
                )
            else:
                doc_id = f"doc-{case_id}-{d['document_type'].lower()}"
                file_url = f'/api/v1/verifications/{case_id}/documents/{doc_id}/file' if d['has_file'] else None
                cursor.execute(
                    f'''INSERT INTO onboarding_verification_documents
                        (id, case_id, document_type, document_label, raw_number, is_mandatory,
                         result, file_url, file_name, mime_type, uploaded_source, uploaded_at)
                        VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'PENDING', {PH}, {PH}, 'image/jpeg', 'PARTNER_APP', {PH})''',
                    (
                        doc_id,
                        case_id,
                        d['document_type'],
                        d['document_label'],
                        d['raw_number'],
                        d['is_mandatory'],
                        file_url,
                        d['file_name'],
                        now,
                    ),
                )

        conn.commit()
        return case_id


def _backfill_pending_partners():
    """Ensures all pending partners across Workmate4u DB tables have an onboarding_verification_cases row."""
    s = _srv()
    PH = s.PH
    partner_ids = []
    seen = set()

    def _collect(cursor, sp_name, sql):
        try:
            if PH == '%s':
                cursor.execute(f'SAVEPOINT {sp_name}')
            cursor.execute(sql)
            for row in cursor.fetchall():
                d = s.dict_from_row(row)
                val = str(next(iter(d.values())) or '').strip()
                if val and val not in seen:
                    seen.add(val)
                    partner_ids.append(val)
            if PH == '%s':
                cursor.execute(f'RELEASE SAVEPOINT {sp_name}')
        except Exception:
            if PH == '%s':
                try:
                    cursor.execute(f'ROLLBACK TO SAVEPOINT {sp_name}')
                except Exception:
                    pass

    try:
        with s.get_db() as (cursor, _):
            _collect(
                cursor,
                'sp_bf_users',
                '''SELECT id FROM users
                   WHERE LOWER(COALESCE(partner_onboarding_status, 'none')) = 'pending'
                      OR LOWER(COALESCE(physical_verification_status, 'none')) = 'pending'
                      OR LOWER(COALESCE(vehicle_verification_status, 'none')) = 'pending'
                   LIMIT 50''',
            )
            _collect(
                cursor,
                'sp_bf_phy',
                '''SELECT CAST(user_id AS VARCHAR) AS uid FROM physical_onboarding_requests
                   WHERE LOWER(COALESCE(status, 'pending')) = 'pending'
                   LIMIT 50''',
            )
            _collect(
                cursor,
                'sp_bf_stores',
                '''SELECT CAST(owner_partner_id AS VARCHAR) AS uid FROM partner_stores
                   WHERE LOWER(COALESCE(verification_status, 'pending')) = 'pending'
                   LIMIT 50''',
            )
            _collect(
                cursor,
                'sp_bf_veh',
                '''SELECT CAST(partner_id AS VARCHAR) AS uid FROM partner_vehicles
                   WHERE LOWER(COALESCE(status, 'pending')) = 'pending'
                   LIMIT 50''',
            )
            _collect(
                cursor,
                'sp_bf_skills',
                '''SELECT CAST(partner_id AS VARCHAR) AS uid FROM partner_skill_verifications
                   WHERE LOWER(COALESCE(status, 'pending')) = 'pending'
                   LIMIT 50''',
            )
            _collect(
                cursor,
                'sp_bf_adm_cases',
                '''SELECT CAST(partner_user_id AS VARCHAR) AS uid FROM onboarding_cases
                   WHERE LOWER(COALESCE(workflow_stage, '')) NOT IN ('approved', 'rejected', 'cancelled', 'closed')
                   LIMIT 50''',
            )
        for uid in partner_ids:
            sync_partner_onboarding_case(uid)
    except Exception as e:
        print(f'[OnboardingSync] backfill warning: {e}')


def _build_case_payload(cursor, case_row):
    s = _srv()
    PH = s.PH
    c = s.dict_from_row(case_row)
    case_id = str(c['id'])
    partner_id = str(c['partner_id'])

    cursor.execute(f'SELECT * FROM users WHERE id = {PH}', (partner_id,))
    u = s.dict_from_row(cursor.fetchone()) or {}

    cursor.execute(
        f'SELECT * FROM partner_stores WHERE owner_partner_id = {PH} ORDER BY created_at DESC LIMIT 1',
        (partner_id,),
    )
    st = s.dict_from_row(cursor.fetchone())

    cursor.execute(
        f'SELECT * FROM physical_onboarding_requests WHERE CAST(user_id AS VARCHAR) = {PH} ORDER BY created_at DESC LIMIT 1',
        (partner_id,),
    )
    phy = s.dict_from_row(cursor.fetchone())

    cursor.execute(
        f'SELECT * FROM onboarding_verification_documents WHERE case_id = {PH} ORDER BY is_mandatory DESC, uploaded_at ASC',
        (case_id,),
    )
    doc_rows = [s.dict_from_row(d) for d in cursor.fetchall()]

    cat_code = _normalize_category_code(
        u.get('partner_category') or (phy or {}).get('partner_category'),
        u.get('partner_subcategory'),
        (phy or {}).get('skills') or '',
    )
    cat_name = _pretty_category_name(cat_code)
    address_line = (
        (st or {}).get('address')
        or u.get('partner_address')
        or (phy or {}).get('address')
        or u.get('location_name')
        or 'Address not provided'
    )
    pincode = str(u.get('partner_pincode') or (phy or {}).get('pincode') or '').strip()

    documents = []
    for d in doc_rows:
        documents.append({
            'id': str(d['id']),
            'document_type': str(d['document_type']),
            'document_label': str(d.get('document_label') or d['document_type']),
            'raw_number': str(d.get('raw_number') or 'Uploaded'),
            'is_mandatory': bool(d.get('is_mandatory', True)),
            'result': str(d.get('result') or 'PENDING'),
            'mismatch_remarks': d.get('mismatch_remarks'),
            'file_url': d.get('file_url'),
            'signed_preview_url': d.get('file_url'),
            'file_name': d.get('file_name'),
            'mime_type': d.get('mime_type') or 'image/jpeg',
            'uploaded_source': d.get('uploaded_source') or 'PARTNER_APP',
            'expiry_date': _iso(d.get('expiry_date')),
            'uploaded_at': _iso(d.get('uploaded_at')),
        })

    return {
        'id': case_id,
        'case_code': str(c['case_code']),
        'status': str(c.get('status') or 'ASSIGNED'),
        'priority': str(c.get('priority') or 'NORMAL'),
        'visit_mode': str(c.get('visit_mode') or 'HOME_VISIT'),
        'assigned_area': str(c.get('assigned_area') or 'All India'),
        'assigned_employee_id': c.get('assigned_employee_id'),
        'assigned_employee_name': c.get('assigned_employee_name'),
        'accepted_at': _iso(c.get('accepted_at')),
        'is_claimed': bool(c.get('assigned_employee_id')),
        'team_name': c.get('team_name') or 'Partner Onboarding Ops',
        'appointment_id': c.get('appointment_id'),
        'scheduled_at': _iso(c.get('scheduled_at')),
        'selected_time_slot': c.get('selected_time_slot'),
        'partner_notified': bool(c.get('partner_notified', False)),
        'partner_notified_at': _iso(c.get('partner_notified_at')),
        'return_reason': c.get('return_reason'),
        'submitted_at': _iso(c.get('submitted_at')),
        'assigned_at': _iso(c.get('assigned_at')),
        'sla_due_at': _iso(c.get('sla_due_at')),
        'aadhaar_verified': bool(c.get('aadhaar_verified', False)),
        'pan_verified': bool(c.get('pan_verified', False)),
        'physical_identity_verified': bool(c.get('physical_identity_verified', False)),
        'realtime_photo_path': c.get('realtime_photo_path'),
        'verified_by_employee_id': c.get('verified_by_employee_id'),
        'verified_by_employee_name': c.get('verified_by_employee_name'),
        'published_to_admin_workspace': bool(c.get('published_to_admin_workspace', False)),
        'partner': {
            'id': partner_id,
            'partner_id': partner_id,
            'full_name': str(u.get('name') or (phy or {}).get('user_name') or 'Partner'),
            'partner_type': 'STORE' if cat_code == 'STORE_BUSINESS' else 'HELPER',
            'business_name': (st or {}).get('store_name'),
            'category_code': cat_code,
            'category_name': cat_name,
            'phone': str(u.get('phone') or (phy or {}).get('primary_phone') or ''),
            'email': str(u.get('email') or (phy or {}).get('email') or ''),
            'address_line': str(address_line),
            'city': str((st or {}).get('city') or u.get('city') or 'India'),
            'postal_code': pincode,
            'latitude': float((st or {}).get('latitude') or u.get('latitude') or 18.5204),
            'longitude': float((st or {}).get('longitude') or u.get('longitude') or 73.8567),
            'experience_years': int(u.get('experience_years') or 1),
            'prior_attempts': 0,
            'kyc_completion_percent': 100 if documents else 60,
        },
        'documents': documents,
    }


# ==========================================================
# 1. EMPLOYEE AUTHENTICATION (/api/v1/employee/auth/*)
# ==========================================================

@onboarding_bp.route('/api/v1/employee/auth/login', methods=['POST'])
def employee_login():
    s = _srv()
    data = request.get_json(silent=True) or {}
    identifier = str(data.get('identifier') or '').strip()
    password = str(data.get('password') or '')

    if not identifier or not password:
        return jsonify({'success': False, 'message': 'Employee ID/Email and password are required.'}), 400

    with s.get_db() as (cursor, _):
        emp = _load_employee_record(cursor, identifier=identifier)

    if not emp or not _verify_employee_password(emp.get('password_hash'), password):
        return jsonify({'success': False, 'message': 'Invalid employee credentials.'}), 401

    if str(emp.get('account_status', 'ACTIVE')).upper() != 'ACTIVE':
        return jsonify({'success': False, 'message': 'Your employee account is suspended or inactive.'}), 403

    token = _issue_employee_token(emp)
    return jsonify({
        'success': True,
        'employee': _employee_to_json(emp),
        'access_token': token,
        'refresh_token': token,
        'requires_otp': False,
        'requires_device_verification': not bool(emp.get('device_verified', True)),
    })


@onboarding_bp.route('/api/v1/employee/auth/verify-otp', methods=['POST'])
def employee_verify_otp():
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    identifier = str(data.get('identifier') or '').strip()
    otp = str(data.get('otp') or '').strip()
    purpose = str(data.get('purpose') or 'LOGIN').upper()

    if not identifier or not otp:
        return jsonify({'success': False, 'message': 'Identifier and OTP are required.'}), 400

    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'''SELECT * FROM onboarding_employee_otps
                WHERE LOWER(identifier) = LOWER({PH}) AND purpose = {PH} AND verified = FALSE
                ORDER BY created_at DESC LIMIT 1''',
            (identifier, purpose),
        )
        row = s.dict_from_row(cursor.fetchone())
        if not row or str(row['otp_code']) != otp:
            return jsonify({'success': False, 'code': 'INVALID_OTP', 'message': 'Invalid verification code.'}), 400
        cursor.execute(
            f'UPDATE onboarding_employee_otps SET verified = TRUE WHERE id = {PH}',
            (row['id'],),
        )
        conn.commit()
    return jsonify({'success': True, 'message': 'OTP verified.'})


@onboarding_bp.route('/api/v1/employee/auth/device-security', methods=['POST'])
@require_onboarding_employee
def employee_device_security():
    s = _srv()
    PH = s.PH
    emp = request.onboarding_employee
    data = request.get_json(silent=True) or {}
    device_pin_hash = str(data.get('device_pin_hash') or '').strip()
    biometric_enabled = bool(data.get('biometric_enabled', False))

    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'''UPDATE onboarding_employees
                SET device_pin_hash = {PH}, biometric_enabled = {PH},
                    device_verified = TRUE, updated_at = {PH}
                WHERE id = {PH}''',
            (generate_password_hash(device_pin_hash, method='pbkdf2:sha256') if device_pin_hash else None,
             biometric_enabled, _now_naive(), emp['id']),
        )
        conn.commit()
    return jsonify({'success': True, 'device_verified': True})


@onboarding_bp.route('/api/v1/employee/auth/change-password', methods=['POST'])
@require_onboarding_employee
def employee_change_password():
    s = _srv()
    PH = s.PH
    emp = request.onboarding_employee
    data = request.get_json(silent=True) or {}
    current_password = str(data.get('current_password') or '')
    new_password = str(data.get('new_password') or '')

    if len(new_password) < 6:
        return jsonify({'success': False, 'message': 'Password must be at least 6 characters.'}), 400
    if current_password and not _verify_employee_password(emp.get('password_hash'), current_password):
        return jsonify({'success': False, 'message': 'Current temporary password is incorrect.'}), 400
    if _verify_employee_password(emp.get('password_hash'), new_password):
        return jsonify({'success': False, 'message': 'New password must be different from your temporary password.'}), 400

    hashed = generate_password_hash(new_password, method='pbkdf2:sha256')
    emp_code = str(emp.get('employee_id') or '')
    emp_email = str(emp.get('official_email') or '')

    with s.get_db() as (cursor, conn):
        # Update WorkmateAdmin `employees` table if present
        try:
            if PH == '%s':
                cursor.execute('SAVEPOINT sp_chg_admin_emp')
            cursor.execute(
                f'''UPDATE employees
                    SET staff_password = {PH}, must_change_password = FALSE
                    WHERE UPPER(COALESCE(emp_id, '')) = UPPER({PH})
                       OR LOWER(COALESCE(email, '')) = LOWER({PH})
                       OR CAST(id AS VARCHAR) = {PH}''',
                (hashed, emp_code, emp_email, str(emp['id'])),
            )
            if PH == '%s':
                cursor.execute('RELEASE SAVEPOINT sp_chg_admin_emp')
        except Exception:
            if PH == '%s':
                try:
                    cursor.execute('ROLLBACK TO SAVEPOINT sp_chg_admin_emp')
                except Exception:
                    pass

        # Update `onboarding_employees` table if present
        cursor.execute(
            f'''UPDATE onboarding_employees
                SET password_hash = {PH}, must_change_password = FALSE, updated_at = {PH}
                WHERE id = {PH} OR UPPER(employee_id) = UPPER({PH})''',
            (hashed, _now_naive(), str(emp['id']), emp_code),
        )
        updated = _load_employee_record(
            cursor,
            employee_db_id=emp['id'],
            source=emp.get('_source'),
        )
        conn.commit()

    fresh_token = _issue_employee_token(updated or emp)
    return jsonify({
        'success': True,
        'employee': _employee_to_json(updated or {**emp, 'must_change_password': False}),
        'access_token': fresh_token,
    })


@onboarding_bp.route('/api/v1/employee/auth/forgot-password', methods=['POST'])
def employee_forgot_password():
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    identifier = str(data.get('identifier') or '').strip()
    if not identifier:
        return jsonify({'success': False, 'message': 'Email or Employee ID is required.'}), 400

    otp_code = '123456'
    challenge_id = f'chg-{uuid.uuid4().hex[:8]}'
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'''SELECT id, employee_id FROM onboarding_employees
                WHERE LOWER(employee_id) = LOWER({PH}) OR LOWER(official_email) = LOWER({PH})
                LIMIT 1''',
            (identifier, identifier),
        )
        emp = s.dict_from_row(cursor.fetchone())
        if emp:
            cursor.execute(
                f'''INSERT INTO onboarding_employee_otps
                    (id, employee_id, identifier, otp_code, purpose, challenge_id, expires_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, 'RESET', {PH}, {PH})''',
                (uuid.uuid4().hex, emp['employee_id'], identifier, otp_code, challenge_id,
                 _now_naive() + datetime.timedelta(minutes=15)),
            )
            conn.commit()
    return jsonify({'success': True, 'challenge_id': challenge_id, 'message': 'OTP dispatched if account exists.'})


@onboarding_bp.route('/api/v1/employee/auth/reset-password', methods=['POST'])
def employee_reset_password():
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    identifier = str(data.get('identifier') or '').strip()
    new_password = str(data.get('new_password') or '')
    if not identifier or len(new_password) < 8:
        return jsonify({'success': False, 'message': 'Valid identifier and new password (min 8 chars) required.'}), 400

    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'''UPDATE onboarding_employees
                SET password_hash = {PH}, must_change_password = FALSE, updated_at = {PH}
                WHERE LOWER(employee_id) = LOWER({PH}) OR LOWER(official_email) = LOWER({PH})''',
            (generate_password_hash(new_password, method='pbkdf2:sha256'), _now_naive(), identifier, identifier),
        )
        conn.commit()
    return jsonify({'success': True, 'message': 'Password reset successful.'})


@onboarding_bp.route('/api/v1/employee/auth/logout', methods=['POST'])
def employee_logout():
    return jsonify({'success': True})


# ==========================================================
# 2. EMPLOYEE DASHBOARD, PROFILE, NOTIFICATIONS & SEARCH
# ==========================================================

@onboarding_bp.route('/api/v1/employee/profile', methods=['GET'])
@require_onboarding_employee
def get_employee_profile():
    return jsonify({'success': True, 'data': _employee_to_json(request.onboarding_employee)})


def _case_matches_employee_area(case_dict, emp):
    """
    Matches WorkmateAdmin's exact area-assignment rules:
    - Shows cases explicitly assigned to this employee, OR
    - Shows unassigned cases matching the employee's assigned_pincodes / assigned_regions
      from WorkmateAdmin `onboarding_team_roster`.
    - If assigned_region is 'All India', shows all cases.
    """
    emp_code = str(emp.get('employee_id') or '').strip().upper()
    case_emp = str(case_dict.get('assigned_employee_id') or '').strip().upper()
    if case_emp:
        return case_emp == emp_code

    reg_raw = str(emp.get('assigned_region') or '').strip()
    pin_raw = str(emp.get('assigned_pincodes') or '').strip()

    if reg_raw.lower() in ('all india', 'all'):
        return True
    if not reg_raw or reg_raw.lower() == 'unassigned':
        if not pin_raw:
            return False

    pins = {p.strip() for p in pin_raw.split(',') if p.strip().isdigit()}
    case_pin = str((case_dict.get('partner') or {}).get('postal_code') or '').strip()
    if case_pin and case_pin in pins:
        return True

    tokens = []
    for part in reg_raw.replace('/', ',').replace('(', ',').replace(')', ',').split(','):
        t = part.strip().lower()
        if len(t) >= 3 and t not in ('unassigned',):
            tokens.append(t)

    p = case_dict.get('partner') or {}
    loc_haystack = ' '.join([
        str(case_dict.get('assigned_area') or ''),
        str(p.get('city') or ''),
        str(p.get('address_line') or ''),
    ]).lower()
    return any(t in loc_haystack for t in tokens)


@onboarding_bp.route('/api/v1/employee/dashboard', methods=['GET'])
@require_onboarding_employee
def get_employee_dashboard():
    s = _srv()
    emp = request.onboarding_employee
    _backfill_pending_partners()
    today = _now_naive().date()
    with s.get_db() as (cursor, _):
        cursor.execute('SELECT * FROM onboarding_verification_cases ORDER BY created_at DESC LIMIT 200')
        all_cases = [_build_case_payload(cursor, r) for r in cursor.fetchall()]

    visible = [c for c in all_cases if _case_matches_employee_area(c, emp)]
    assigned = sum(1 for c in visible if str(c.get('status')).upper() not in ('APPROVED', 'REJECTED'))
    completed = sum(1 for c in visible if str(c.get('status')).upper() in ('APPROVED', 'SUBMITTED'))
    pending_sub = sum(1 for c in visible if str(c.get('status')).upper() in ('CHECKED_IN', 'IN_PROGRESS', 'RETURNED_FOR_CORRECTION'))
    todays_appts = 0
    for c in visible:
        sched = c.get('scheduled_at')
        if sched and str(sched)[:10] == today.isoformat():
            todays_appts += 1

    return jsonify({
        'assigned_cases': assigned,
        'todays_appointments': todays_appts,
        'completed_verifications': completed,
        'pending_submissions': pending_sub,
    })


@onboarding_bp.route('/api/v1/employee/notifications', methods=['GET'])
@require_onboarding_employee
def get_employee_notifications():
    s = _srv()
    PH = s.PH
    emp = request.onboarding_employee
    with s.get_db() as (cursor, _):
        cursor.execute(
            f'''SELECT * FROM onboarding_employee_notifications
                WHERE employee_id IS NULL OR employee_id = {PH}
                ORDER BY created_at DESC LIMIT 50''',
            (emp['employee_id'],),
        )
        rows = [s.dict_from_row(r) for r in cursor.fetchall()]
    return jsonify([
        {
            'id': str(r['id']),
            'title': str(r['title']),
            'body': str(r['body']),
            'category': str(r.get('category') or 'SYSTEM'),
            'created_at': _iso(r.get('created_at')),
            'is_read': bool(r.get('is_read', False)),
            'case_id': r.get('case_id'),
        }
        for r in rows
    ])


@onboarding_bp.route('/api/v1/employee/notifications/<notif_id>/read', methods=['POST'])
@require_onboarding_employee
def mark_employee_notification_read(notif_id):
    s = _srv()
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'UPDATE onboarding_employee_notifications SET is_read = TRUE WHERE id = {s.PH}',
            (notif_id,),
        )
        conn.commit()
    return jsonify({'success': True})


@onboarding_bp.route('/api/v1/employee/search', methods=['GET'])
@require_onboarding_employee
def employee_global_search():
    return list_verification_cases()


@onboarding_bp.route('/api/v1/employee/visits/history', methods=['GET'])
@require_onboarding_employee
def employee_visit_history():
    s = _srv()
    with s.get_db() as (cursor, _):
        cursor.execute(
            '''SELECT * FROM onboarding_verification_cases
               WHERE status IN ('SUBMITTED', 'APPROVED', 'REJECTED', 'NO_SHOW')
               ORDER BY updated_at DESC LIMIT 50'''
        )
        cases = [_build_case_payload(cursor, r) for r in cursor.fetchall()]
    return jsonify(cases)


# ==========================================================
# 3. VERIFICATION CASES, DOCUMENTS & CHECKLISTS
# ==========================================================

@onboarding_bp.route('/api/v1/verifications', methods=['GET'])
@require_onboarding_employee
def list_verification_cases():
    s = _srv()
    emp = request.onboarding_employee
    _backfill_pending_partners()

    status = (request.args.get('status') or '').strip().upper()
    category = (request.args.get('category') or '').strip().upper()
    priority = (request.args.get('priority') or '').strip().upper()
    q = (request.args.get('q') or '').strip().lower()
    area = (request.args.get('area') or '').strip().lower()
    lat_raw = request.args.get('lat')
    lng_raw = request.args.get('lng')
    agent_lat = float(lat_raw) if lat_raw not in (None, '') else None
    agent_lng = float(lng_raw) if lng_raw not in (None, '') else None

    with s.get_db() as (cursor, _):
        cursor.execute('SELECT * FROM onboarding_verification_cases ORDER BY created_at DESC LIMIT 200')
        rows = cursor.fetchall()
        results = [_build_case_payload(cursor, r) for r in rows]

    filtered = []
    for c in results:
        # Show cases matching employee's assigned area OR open/claimed physical onboarding requests
        is_physical_req = str(c.get('visit_mode') or '').upper() in ('HOME_VISIT', 'STORE_VISIT')
        if not is_physical_req and not _case_matches_employee_area(c, emp):
            continue
        if status and c['status'].upper() != status:
            continue
        if priority and c['priority'].upper() != priority:
            continue
        if category and c['partner']['category_code'].upper() != category:
            continue
        if area and area not in ('all india', 'unassigned', '') and area not in c['assigned_area'].lower() and area not in c['partner']['city'].lower():
            continue
        if q:
            haystack = ' '.join([
                c['case_code'],
                c['partner']['full_name'],
                c['partner']['category_name'],
                c['partner']['city'],
                c['partner'].get('business_name') or '',
                c.get('assigned_employee_name') or '',
            ]).lower()
            if q not in haystack:
                continue
        if agent_lat is not None and agent_lng is not None:
            c['distance_km'] = _haversine_km(
                agent_lat, agent_lng,
                c['partner']['latitude'], c['partner']['longitude'],
            )
        filtered.append(c)

    if agent_lat is not None and agent_lng is not None:
        # Nearest unclaimed requests first, then claimed/completed
        filtered.sort(key=lambda c: (
            1 if c.get('is_claimed') else 0,
            c.get('distance_km') if c.get('distance_km') is not None else 999999.0,
        ))

    return jsonify(filtered)


@onboarding_bp.route('/api/v1/verifications/<case_id>', methods=['GET'])
@require_onboarding_employee
def get_verification_case_details(case_id):
    s = _srv()
    with s.get_db() as (cursor, _):
        cursor.execute(f'SELECT * FROM onboarding_verification_cases WHERE id = {s.PH}', (case_id,))
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Verification case not found'}), 404
        payload = _build_case_payload(cursor, row)
    return jsonify(payload)


@onboarding_bp.route('/api/v1/verifications/<case_id>/documents', methods=['GET', 'POST'])
@require_onboarding_employee
def verification_case_documents(case_id):
    s = _srv()
    PH = s.PH
    if request.method == 'GET':
        with s.get_db() as (cursor, _):
            cursor.execute(
                f'SELECT * FROM onboarding_verification_documents WHERE case_id = {PH} ORDER BY is_mandatory DESC, uploaded_at ASC',
                (case_id,),
            )
            docs = [s.dict_from_row(r) for r in cursor.fetchall()]
        return jsonify([
            {
                'id': str(d['id']),
                'document_type': str(d['document_type']),
                'document_label': str(d.get('document_label') or d['document_type']),
                'raw_number': str(d.get('raw_number') or 'Uploaded'),
                'is_mandatory': bool(d.get('is_mandatory', True)),
                'result': str(d.get('result') or 'PENDING'),
                'mismatch_remarks': d.get('mismatch_remarks'),
                'file_url': d.get('file_url'),
                'signed_preview_url': d.get('file_url'),
                'file_name': d.get('file_name'),
                'mime_type': d.get('mime_type') or 'image/jpeg',
                'uploaded_source': d.get('uploaded_source') or 'PARTNER_APP',
                'expiry_date': _iso(d.get('expiry_date')),
                'uploaded_at': _iso(d.get('uploaded_at')),
            }
            for d in docs
        ])

    data = request.get_json(silent=True) or {}
    doc_type = str(data.get('document_type') or 'OTHER').strip().upper()
    doc_label = str(data.get('document_label') or doc_type).strip()
    raw_number = str(data.get('raw_number') or '').strip()
    is_mandatory = bool(data.get('is_mandatory', True))
    uploaded_source = str(data.get('uploaded_source') or 'ONBOARDING_MANUAL')
    file_path = data.get('file_path')
    expiry_date = data.get('expiry_date')
    now = _now_naive()
    doc_id = f'doc-manual-{uuid.uuid4().hex[:8]}'

    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'''INSERT INTO onboarding_verification_documents
                (id, case_id, document_type, document_label, raw_number, is_mandatory,
                 result, file_url, file_name, uploaded_source, expiry_date, uploaded_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'PENDING', {PH}, {PH}, {PH}, {PH}, {PH})''',
            (doc_id, case_id, doc_type, doc_label, raw_number, is_mandatory,
             file_path, f'{doc_type.lower()}_manual.jpg', uploaded_source, expiry_date, now),
        )
        conn.commit()
    return jsonify({'success': True, 'id': doc_id}), 201


@onboarding_bp.route('/api/v1/verifications/<case_id>/documents/<doc_id>/review', methods=['POST'])
@require_onboarding_employee
def review_verification_document(case_id, doc_id):
    s = _srv()
    PH = s.PH
    emp = request.onboarding_employee
    data = request.get_json(silent=True) or {}
    result = str(data.get('result') or 'VERIFIED').upper()
    remarks = str(data.get('remarks') or '').strip()
    now = _now_naive()

    with s.get_db() as (cursor, conn):
        _, auth_err = _assert_case_actor_authorized(cursor, case_id, emp)
        if auth_err:
            return auth_err
        cursor.execute(
            f'''UPDATE onboarding_verification_documents
                SET result = {PH}, mismatch_remarks = {PH}, reviewed_by = {PH}, reviewed_at = {PH}
                WHERE id = {PH} AND case_id = {PH}''',
            (result, remarks or None, emp['employee_id'], now, doc_id, case_id),
        )
        if result in ('MISMATCH', 'CORRECTION_REQUESTED'):
            cursor.execute(f'SELECT partner_id FROM onboarding_verification_cases WHERE id = {PH}', (case_id,))
            c_row = s.dict_from_row(cursor.fetchone())
            if c_row:
                s._safe_insert_verification_notif(
                    cursor,
                    str(c_row['partner_id']),
                    'onboarding_document_review',
                    'Document Review Update',
                    remarks or 'One of your onboarding documents needs attention.',
                    now.isoformat(),
                )
        conn.commit()
    return jsonify({'success': True, 'result': result})


@onboarding_bp.route('/api/v1/verifications/<case_id>/documents/<doc_id>/signed-url', methods=['GET'])
@require_onboarding_employee
def get_document_signed_url(case_id, doc_id):
    url = f"{request.host_url.rstrip('/')}/api/v1/verifications/{case_id}/documents/{doc_id}/file"
    return jsonify({'signed_url': url, 'url': url})


@onboarding_bp.route('/api/v1/verifications/<case_id>/documents/<doc_id>/file', methods=['GET'])
def serve_document_file(case_id, doc_id):
    """Serves the partner's uploaded base64 or stored KYC image for DocumentReviewScreen."""
    s = _srv()
    PH = s.PH
    with s.get_db() as (cursor, _):
        cursor.execute(
            f'SELECT partner_id FROM onboarding_verification_cases WHERE id = {PH}',
            (case_id,),
        )
        c_row = s.dict_from_row(cursor.fetchone())
        cursor.execute(
            f'SELECT document_type, file_url FROM onboarding_verification_documents WHERE id = {PH}',
            (doc_id,),
        )
        d_row = s.dict_from_row(cursor.fetchone())
        if not c_row or not d_row:
            return jsonify({'success': False, 'message': 'Document not found'}), 404

        partner_id = str(c_row['partner_id'])
        doc_type = str(d_row['document_type']).upper()

        cursor.execute(f'SELECT * FROM users WHERE id = {PH}', (partner_id,))
        u = s.dict_from_row(cursor.fetchone()) or {}

        raw_img = None
        if doc_type in ('AADHAAR_REF', 'AADHAAR'):
            raw_img = u.get('aadhaar_front_image') or u.get('kyc_document_image')
        elif doc_type == 'PAN':
            raw_img = u.get('pan_front_image')
        elif doc_type == 'LIVE_SELFIE':
            raw_img = u.get('kyc_live_selfie') or u.get('partner_live_photo')
        elif doc_type in ('DRIVING_LICENCE', 'VEHICLE_RC'):
            cursor.execute(
                f'SELECT dl_image, rc_image FROM partner_vehicles WHERE partner_id = {PH} ORDER BY created_at DESC LIMIT 1',
                (partner_id,),
            )
            v = s.dict_from_row(cursor.fetchone()) or {}
            raw_img = v.get('dl_image') if doc_type == 'DRIVING_LICENCE' else v.get('rc_image')
        elif doc_type == 'BUSINESS_REG':
            cursor.execute(
                f'SELECT kyc_doc_url, store_photo_url FROM partner_stores WHERE owner_partner_id = {PH} ORDER BY created_at DESC LIMIT 1',
                (partner_id,),
            )
            st = s.dict_from_row(cursor.fetchone()) or {}
            raw_img = st.get('kyc_doc_url') or st.get('store_photo_url')

    if not raw_img:
        return jsonify({'success': False, 'message': 'Image not uploaded'}), 404

    raw_str = str(raw_img).strip()
    if raw_str.startswith('http://') or raw_str.startswith('https://'):
        return jsonify({'url': raw_str})

    # Decode base64 image (with or without data:image/...;base64, prefix)
    mime = 'image/jpeg'
    b64_data = raw_str
    if raw_str.startswith('data:'):
        header, _, b64_data = raw_str.partition(',')
        m = re.match(r'data:([^;]+);base64', header)
        if m:
            mime = m.group(1)
    try:
        img_bytes = base64.b64decode(b64_data)
        return Response(img_bytes, mimetype=mime)
    except Exception:
        return jsonify({'success': False, 'message': 'Invalid image encoding'}), 400


@onboarding_bp.route('/api/v1/verifications/<case_id>/schedule-slot', methods=['POST'])
@require_onboarding_employee
def schedule_verification_slot(case_id):
    s = _srv()
    PH = s.PH
    emp = request.onboarding_employee
    data = request.get_json(silent=True) or {}
    scheduled_at_str = data.get('scheduled_at')
    slot_label = str(data.get('slot_label') or '10:30 AM - 11:30 AM')
    visit_mode = str(data.get('visit_mode') or 'HOME_VISIT').upper()
    now = _now_naive()

    try:
        scheduled_dt = datetime.datetime.fromisoformat(str(scheduled_at_str).replace('Z', '+00:00')).replace(tzinfo=None)
    except Exception:
        scheduled_dt = now + datetime.timedelta(hours=2)

    with s.get_db() as (cursor, conn):
        c_row, auth_err = _assert_case_actor_authorized(cursor, case_id, emp)
        if auth_err:
            return auth_err

        partner_id = str(c_row['partner_id'])
        cursor.execute(f'SELECT name, phone, partner_address, partner_category FROM users WHERE id = {PH}', (partner_id,))
        u = s.dict_from_row(cursor.fetchone()) or {}

        apt_id = c_row.get('appointment_id') or f'apt-{uuid.uuid4().hex[:8]}'
        cursor.execute(f'SELECT id FROM onboarding_appointments WHERE id = {PH}', (apt_id,))
        if cursor.fetchone():
            cursor.execute(
                f'''UPDATE onboarding_appointments
                    SET scheduled_at = {PH}, slot_label = {PH}, visit_mode = {PH},
                        status = 'CONFIRMED', assigned_employee_id = {PH}, partner_notified = TRUE, updated_at = {PH}
                    WHERE id = {PH}''',
                (scheduled_dt, slot_label, visit_mode, emp['employee_id'], now, apt_id),
            )
        else:
            cursor.execute(
                f'''INSERT INTO onboarding_appointments
                    (id, case_id, case_code, partner_id, partner_name, category_name, visit_mode,
                     scheduled_at, slot_label, location_address, status, partner_phone,
                     assigned_area, assigned_employee_id, partner_notified, created_at, updated_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'CONFIRMED', {PH}, {PH}, {PH}, TRUE, {PH}, {PH})''',
                (
                    apt_id,
                    case_id,
                    c_row['case_code'],
                    partner_id,
                    u.get('name') or 'Partner',
                    _pretty_category_name(_normalize_category_code(u.get('partner_category'), '')),
                    visit_mode,
                    scheduled_dt,
                    slot_label,
                    u.get('partner_address') or 'Partner Address',
                    u.get('phone') or '',
                    c_row.get('assigned_area') or 'All India',
                    emp['employee_id'],
                    now,
                    now,
                ),
            )

        cursor.execute(
            f'''UPDATE onboarding_verification_cases
                SET status = 'SCHEDULED', appointment_id = {PH}, scheduled_at = {PH},
                    selected_time_slot = {PH}, visit_mode = {PH}, assigned_employee_id = {PH},
                    partner_notified = TRUE, partner_notified_at = {PH}, updated_at = {PH}
                WHERE id = {PH}''',
            (apt_id, scheduled_dt, slot_label, visit_mode, emp['employee_id'], now, now, case_id),
        )

        # Notify Partner in Workmate4u Partner App!
        s._safe_insert_verification_notif(
            cursor,
            partner_id,
            'onboarding_visit_scheduled',
            'Verification Visit Scheduled 📅',
            f"Workmate4U Agent {emp['full_name']} has scheduled your verification visit for {slot_label}. Please keep your original Aadhaar & PAN ready.",
            now.isoformat(),
        )
        conn.commit()

    return jsonify({'success': True, 'appointment_id': apt_id, 'status': 'SCHEDULED'})


@onboarding_bp.route('/api/v1/verifications/<case_id>/assign', methods=['POST'])
@require_onboarding_employee
def assign_verification_case(case_id):
    """
    Atomically claims/accepts an onboarding request for the authenticated employee.
    Uses a conditional UPDATE so concurrent requests cannot double-claim a case.
    """
    s = _srv()
    PH = s.PH
    emp = request.onboarding_employee
    emp_code = str(emp['employee_id'])
    emp_name = str(emp['full_name'])
    now = _now_naive()

    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'''UPDATE onboarding_verification_cases
                SET assigned_employee_id = {PH},
                    assigned_employee_name = {PH},
                    accepted_at = {PH},
                    updated_at = {PH}
                WHERE id = {PH}
                  AND COALESCE(assigned_employee_id, '') = ''
                  AND status NOT IN ('APPROVED', 'REJECTED')''',
            (emp_code, emp_name, now, now, case_id),
        )
        if cursor.rowcount == 0:
            cursor.execute(f'SELECT * FROM onboarding_verification_cases WHERE id = {PH}', (case_id,))
            existing = s.dict_from_row(cursor.fetchone())
            if not existing:
                return jsonify({'success': False, 'message': 'Verification request not found'}), 404
            holder_id = str(existing.get('assigned_employee_id') or '')
            holder_name = str(existing.get('assigned_employee_name') or holder_id or 'another member')
            if holder_id.upper() != emp_code.upper():
                return jsonify({
                    'success': False,
                    'code': 'CASE_ALREADY_ACCEPTED',
                    'assigned_employee_id': holder_id,
                    'assigned_employee_name': holder_name,
                    'message': f'Already accepted by {holder_name}.',
                }), 409
            payload = _build_case_payload(cursor, existing)
            return jsonify({'success': True, 'case': payload})

        cursor.execute(f'SELECT * FROM onboarding_verification_cases WHERE id = {PH}', (case_id,))
        updated_row = cursor.fetchone()
        updated_dict = s.dict_from_row(updated_row)

        # Mirror assignment to WorkmateAdmin's onboarding_cases table if present
        try:
            if PH == '%s':
                cursor.execute('SAVEPOINT sp_sync_adm_case')
            cursor.execute(
                f'''UPDATE onboarding_cases
                    SET assigned_member_code = {PH}, assigned_by = {PH}, assigned_at = {PH},
                        workflow_stage = CASE WHEN workflow_stage IN ('New Request', 'Submitted by Partner') THEN 'Assigned to Agent' ELSE workflow_stage END,
                        updated_at = {PH}
                    WHERE case_code = {PH} OR CAST(partner_user_id AS VARCHAR) = {PH}''',
                (emp_code, emp_name, now, now, updated_dict['case_code'], str(updated_dict['partner_id'])),
            )
            if PH == '%s':
                cursor.execute('RELEASE SAVEPOINT sp_sync_adm_case')
        except Exception:
            if PH == '%s':
                try:
                    cursor.execute('ROLLBACK TO SAVEPOINT sp_sync_adm_case')
                except Exception:
                    pass

        # Notify Partner in Partner App
        s._safe_insert_verification_notif(
            cursor,
            str(updated_dict['partner_id']),
            'onboarding_agent_assigned',
            'Verification Agent Assigned',
            f'{emp_name} has accepted your physical verification request and will schedule your visit shortly.',
            now.isoformat(),
        )
        payload = _build_case_payload(cursor, updated_row)
        conn.commit()

    return jsonify({'success': True, 'case': payload})


def _apply_partner_verification_outcome(cursor, partner_id, outcome, notes, verified_by_name, now_dt):
    """Synchronizes verification approval / rejection / correction directly to Workmate4u DB tables."""
    s = _srv()
    PH = s.PH
    now_iso = now_dt.isoformat()

    if outcome == 'APPROVED':
        cursor.execute(
            f'''UPDATE users
                SET partner_onboarding_status = 'verified',
                    partner_onboarding_notes = NULL,
                    physical_verification_status = 'verified',
                    kyc_status = 'verified',
                    kyc_verified_at = COALESCE(kyc_verified_at, {PH}),
                    vehicle_verification_status = CASE WHEN COALESCE(vehicle_verification_status, 'none') = 'pending' THEN 'verified' ELSE vehicle_verification_status END
                WHERE id = {PH}''',
            (now_dt, partner_id),
        )
        cursor.execute(
            f"UPDATE physical_onboarding_requests SET status = 'verified', updated_at = {PH} WHERE CAST(user_id AS VARCHAR) = {PH} AND status = 'pending'",
            (now_dt, partner_id),
        )
        cursor.execute(
            f"UPDATE partner_stores SET verification_status = 'verified', is_verified = TRUE, updated_at = {PH} WHERE owner_partner_id = {PH} AND verification_status = 'pending'",
            (now_iso, partner_id),
        )
        cursor.execute(
            f"UPDATE partner_vehicles SET status = 'verified', updated_at = {PH} WHERE partner_id = {PH} AND status = 'pending'",
            (now_iso, partner_id),
        )
        cursor.execute(
            f"UPDATE partner_skill_verifications SET status = 'verified', updated_at = {PH} WHERE partner_id = {PH} AND status = 'pending'",
            (now_iso, partner_id),
        )
        s._safe_insert_verification_notif(
            cursor,
            partner_id,
            'physical_onboarding_approved',
            'Partner Verification Approved! 🛡️',
            f'Congratulations! Your Workmate4U verification has been approved by {verified_by_name}. Your Partner dashboard is now unlocked.',
            now_iso,
        )
    elif outcome == 'REJECTED':
        cursor.execute(
            f'''UPDATE users
                SET partner_onboarding_status = 'rejected',
                    partner_onboarding_notes = {PH},
                    physical_verification_status = 'rejected',
                    kyc_status = CASE WHEN LOWER(COALESCE(kyc_status, 'none')) = 'verified' THEN kyc_status ELSE 'rejected' END,
                    vehicle_verification_status = CASE WHEN COALESCE(vehicle_verification_status, 'none') = 'pending' THEN 'rejected' ELSE vehicle_verification_status END
                WHERE id = {PH}''',
            (notes or 'Verification rejected by Onboarding team.', partner_id),
        )
        cursor.execute(
            f"UPDATE physical_onboarding_requests SET status = 'rejected', updated_at = {PH} WHERE CAST(user_id AS VARCHAR) = {PH} AND status = 'pending'",
            (now_dt, partner_id),
        )
        cursor.execute(
            f"UPDATE partner_stores SET verification_status = 'rejected', is_verified = FALSE, updated_at = {PH} WHERE owner_partner_id = {PH} AND verification_status = 'pending'",
            (now_iso, partner_id),
        )
        cursor.execute(
            f"UPDATE partner_vehicles SET status = 'rejected', reject_reason = {PH}, updated_at = {PH} WHERE partner_id = {PH} AND status = 'pending'",
            (notes or 'Rejected during verification', now_iso, partner_id),
        )
        cursor.execute(
            f"UPDATE partner_skill_verifications SET status = 'rejected', reject_reason = {PH}, updated_at = {PH} WHERE partner_id = {PH} AND status = 'pending'",
            (notes or 'Rejected during verification', now_iso, partner_id),
        )
        s._safe_insert_verification_notif(
            cursor,
            partner_id,
            'physical_onboarding_rejected',
            'Verification Update Required',
            notes or 'Your verification could not be approved. Please review and resubmit.',
            now_iso,
        )
    elif outcome == 'RETURNED_FOR_CORRECTION':
        cursor.execute(
            f'''UPDATE users
                SET partner_onboarding_notes = {PH}
                WHERE id = {PH}''',
            (notes or 'Please update your verification documents.', partner_id),
        )
        s._safe_insert_verification_notif(
            cursor,
            partner_id,
            'onboarding_correction_requested',
            'Correction Requested on Verification',
            notes or 'Our verification agent requested updated details/documents for your onboarding.',
            now_iso,
        )


@onboarding_bp.route('/api/v1/verifications/<case_id>/submit', methods=['POST'])
@require_onboarding_employee
def submit_verification_case(case_id):
    s = _srv()
    PH = s.PH
    emp = request.onboarding_employee
    data = request.get_json(silent=True) or {}
    now = _now_naive()

    with s.get_db() as (cursor, conn):
        c_row, auth_err = _assert_case_actor_authorized(cursor, case_id, emp)
        if auth_err:
            return auth_err

        partner_id = str(c_row['partner_id'])
        is_streamlined = bool(data.get('publish_to_admin_workspace'))
        rec = str(data.get('recommendation') or ('APPROVE' if is_streamlined else 'APPROVE')).upper()
        remarks = str(data.get('remarks') or '').strip()

        if is_streamlined or rec == 'APPROVE':
            next_status = 'APPROVED'
        elif rec == 'REJECT':
            next_status = 'REJECTED'
        elif rec == 'REQUEST_CORRECTION':
            next_status = 'RETURNED_FOR_CORRECTION'
        elif rec == 'NO_SHOW':
            next_status = 'NO_SHOW'
        else:
            next_status = 'SUBMITTED'

        aadhaar_ok = bool(data.get('aadhaar_verified', next_status == 'APPROVED'))
        pan_ok = bool(data.get('pan_verified', next_status == 'APPROVED'))
        dl_ok = bool(data.get('driving_licence_verified', False))
        phy_ok = bool(data.get('physical_identity_verified', next_status == 'APPROVED'))
        photo_path = data.get('realtime_photo_path')

        cursor.execute(
            f'''UPDATE onboarding_verification_cases
                SET status = {PH}, recommendation = {PH}, return_reason = {PH},
                    aadhaar_verified = {PH}, pan_verified = {PH}, driving_licence_verified = {PH},
                    physical_identity_verified = {PH}, realtime_photo_path = COALESCE({PH}, realtime_photo_path),
                    verified_by_employee_id = {PH}, verified_by_employee_name = {PH},
                    published_to_admin_workspace = {PH}, draft_payload = {PH},
                    submitted_at = {PH}, updated_at = {PH}
                WHERE id = {PH}''',
            (
                next_status,
                rec,
                remarks or None,
                aadhaar_ok,
                pan_ok,
                dl_ok,
                phy_ok,
                photo_path,
                emp['employee_id'],
                emp['full_name'],
                next_status == 'APPROVED',
                json.dumps(data),
                now,
                now,
                case_id,
            ),
        )

        if next_status == 'APPROVED':
            cursor.execute(
                f'''UPDATE onboarding_verification_documents
                    SET result = 'VERIFIED', reviewed_by = {PH}, reviewed_at = {PH}
                    WHERE case_id = {PH} AND result = 'PENDING' ''',
                (emp['employee_id'], now, case_id),
            )
            cursor.execute(
                f'''INSERT INTO onboarding_admin_workspace_records
                    (id, case_id, case_code, partner_id, partner_name, category_name, assigned_area,
                     phone_number, aadhaar_verified, pan_verified, driving_licence_verified,
                     physical_identity_verified, realtime_photo_path, verified_by_employee_id,
                     verified_by_employee_name, workspace_status, verified_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'VERIFIED_BY_ONBOARDING', {PH})
                    ON CONFLICT (case_id) DO UPDATE SET
                        aadhaar_verified = EXCLUDED.aadhaar_verified,
                        pan_verified = EXCLUDED.pan_verified,
                        driving_licence_verified = EXCLUDED.driving_licence_verified,
                        physical_identity_verified = EXCLUDED.physical_identity_verified,
                        verified_by_employee_id = EXCLUDED.verified_by_employee_id,
                        verified_by_employee_name = EXCLUDED.verified_by_employee_name,
                        verified_at = EXCLUDED.verified_at''',
                (
                    f'ws-{case_id}',
                    case_id,
                    c_row['case_code'],
                    partner_id,
                    str(data.get('partner_name') or 'Partner'),
                    str(data.get('category_name') or 'Service Partner'),
                    str(data.get('assigned_area') or c_row.get('assigned_area') or 'All India'),
                    str(data.get('phone_number') or ''),
                    aadhaar_ok,
                    pan_ok,
                    dl_ok,
                    phy_ok,
                    photo_path,
                    emp['employee_id'],
                    emp['full_name'],
                    now,
                ),
            )

        _apply_partner_verification_outcome(cursor, partner_id, next_status, remarks, emp['full_name'], now)
        conn.commit()

    return jsonify({
        'success': True,
        'submission_reference': f'SUB-{c_row["case_code"]}',
        'status': next_status,
    })


@onboarding_bp.route('/api/v1/verifications/<case_id>/decision', methods=['POST'])
@require_onboarding_employee
def decide_verification_case(case_id):
    return submit_verification_case(case_id)


@onboarding_bp.route('/api/v1/verifications/checklists/template/<category_code>', methods=['GET'])
@require_onboarding_employee
def get_checklist_template(category_code):
    code = category_code.upper()
    common_questions = [
        {
            'id': 'q_identity_original',
            'prompt': 'Original government ID matches partner profile details',
            'field_type': 'BOOLEAN',
            'required': True,
        },
        {
            'id': 'q_behavior_briefing',
            'prompt': 'Partner briefed on Workmate4U safety & service standards',
            'field_type': 'BOOLEAN',
            'required': True,
        },
    ]
    if code == 'STORE_BUSINESS':
        specific = [
            {'id': 'q_store_signage', 'prompt': 'Physical storefront signage matches registered business name', 'field_type': 'BOOLEAN', 'required': True},
            {'id': 'q_store_inventory', 'prompt': 'Active inventory & operational counter verified on premises', 'field_type': 'BOOLEAN', 'required': True},
        ]
        evidence = [
            {'id': 'ev_storefront', 'label': 'Storefront Exterior with Signage', 'required': True},
            {'id': 'ev_interior', 'label': 'Store Interior & Counter', 'required': True},
            {'id': 'ev_owner_selfie', 'label': 'Authorized Signatory Live Photo', 'required': True},
        ]
    elif code in ('DRIVER', 'DELIVERY_PARTNER'):
        specific = [
            {'id': 'q_drv_dl_physical', 'prompt': 'Original Driving Licence inspected (not expired)', 'field_type': 'BOOLEAN', 'required': True},
            {'id': 'q_drv_vehicle_rc', 'prompt': 'Vehicle RC & active insurance physically verified', 'field_type': 'BOOLEAN', 'required': True},
        ]
        evidence = [
            {'id': 'ev_partner_live', 'label': 'Partner Live Verification Photo', 'required': True},
            {'id': 'ev_tools_kit', 'label': 'Vehicle & RC Photo', 'required': True},
        ]
    else:
        specific = [
            {'id': 'q_gen_tools', 'prompt': 'Required service tools / hygiene kit inspected', 'field_type': 'BOOLEAN', 'required': True},
            {'id': 'q_gen_experience', 'prompt': 'Practical skill/background declaration verified', 'field_type': 'BOOLEAN', 'required': True},
        ]
        evidence = [
            {'id': 'ev_partner_live', 'label': 'Partner Live Verification Photo', 'required': True},
            {'id': 'ev_address_proof', 'label': 'Premise / Address Exterior Photo', 'required': True},
            {'id': 'ev_tools_kit', 'label': 'Tools / Equipment Photo', 'required': True},
        ]

    return jsonify({
        'template_id': f'tpl_{code}',
        'category_code': code,
        'category_name': _pretty_category_name(code),
        'version': 3,
        'questions': common_questions + specific,
        'required_evidence': evidence,
    })


# ==========================================================
# 4. APPOINTMENTS & ADMIN WORKSPACE SYNC
# ==========================================================

@onboarding_bp.route('/api/v1/appointments', methods=['GET'])
@require_onboarding_employee
def list_appointments():
    s = _srv()
    PH = s.PH
    rows = []
    try:
        with s.get_db() as (cursor, _):
            try:
                if PH == '%s':
                    cursor.execute('SAVEPOINT sp_apt_q')
                cursor.execute('SELECT * FROM onboarding_appointments ORDER BY id DESC LIMIT 100')
                rows = [s.dict_from_row(r) for r in cursor.fetchall()]
                if PH == '%s':
                    cursor.execute('RELEASE SAVEPOINT sp_apt_q')
            except Exception:
                if PH == '%s':
                    try:
                        cursor.execute('ROLLBACK TO SAVEPOINT sp_apt_q')
                    except Exception:
                        pass
                rows = []

            if not rows:
                cursor.execute(
                    '''SELECT * FROM onboarding_verification_cases
                       WHERE scheduled_at IS NOT NULL
                       ORDER BY scheduled_at ASC LIMIT 100'''
                )
                for c_row in cursor.fetchall():
                    c = _build_case_payload(cursor, c_row)
                    p = c.get('partner') or {}
                    rows.append({
                        'id': c.get('appointment_id') or f"apt-{c['id']}",
                        'case_id': c['id'],
                        'case_code': c['case_code'],
                        'partner_name': p.get('business_name') or p.get('full_name') or 'Partner',
                        'category_name': p.get('category_name') or 'Service Partner',
                        'visit_mode': c.get('visit_mode') or 'HOME_VISIT',
                        'scheduled_at': c.get('scheduled_at'),
                        'slot_label': c.get('selected_time_slot') or '',
                        'location_address': f"{p.get('address_line') or ''}, {p.get('city') or ''}".strip(', '),
                        'status': 'CONFIRMED',
                        'partner_phone': p.get('phone') or '',
                        'assigned_area': c.get('assigned_area') or 'All India',
                        'partner_notified': bool(c.get('partner_notified', False)),
                    })
    except Exception as e:
        print(f'[OnboardingAppointments] list warning: {e}')
        return jsonify([])

    return jsonify([
        {
            'id': str(r.get('id') or ''),
            'case_id': str(r.get('case_id') or ''),
            'case_code': str(r.get('case_code') or r.get('case_id') or ''),
            'partner_name': str(r.get('partner_name') or 'Partner'),
            'category_name': str(r.get('category_name') or 'Service Partner'),
            'visit_mode': str(r.get('visit_mode') or 'HOME_VISIT'),
            'scheduled_at': _iso(r.get('scheduled_at') or r.get('appointment_date') or r.get('created_at')),
            'slot_label': str(r.get('slot_label') or r.get('time_slot') or ''),
            'location_address': str(r.get('location_address') or ''),
            'status': str(r.get('status') or 'CONFIRMED'),
            'partner_phone': str(r.get('partner_phone') or ''),
            'assigned_area': str(r.get('assigned_area') or 'All India'),
            'partner_notified': bool(r.get('partner_notified', False)),
        }
        for r in rows
    ])


@onboarding_bp.route('/api/v1/appointments/<apt_id>', methods=['PATCH'])
@require_onboarding_employee
def update_appointment(apt_id):
    s = _srv()
    PH = s.PH
    data = request.get_json(silent=True) or {}
    now = _now_naive()
    with s.get_db() as (cursor, conn):
        cursor.execute(
            f'''UPDATE onboarding_appointments
                SET status = COALESCE({PH}, status),
                    slot_label = COALESCE({PH}, slot_label),
                    notes = COALESCE({PH}, notes),
                    updated_at = {PH}
                WHERE id = {PH}''',
            (data.get('status'), data.get('slot_label'), data.get('reason'), now, apt_id),
        )
        conn.commit()
    return jsonify({'success': True})


@onboarding_bp.route('/api/v1/admin/onboarding-workspace/verified-partners', methods=['GET'])
def list_admin_workspace_verified_partners():
    s = _srv()
    with s.get_db() as (cursor, _):
        cursor.execute('SELECT * FROM onboarding_admin_workspace_records ORDER BY verified_at DESC LIMIT 100')
        rows = [s.dict_from_row(r) for r in cursor.fetchall()]
    return jsonify([
        {
            'case_id': str(r['case_id']),
            'case_code': str(r.get('case_code') or ''),
            'partner_id': str(r['partner_id']),
            'partner_name': str(r.get('partner_name') or ''),
            'category_name': str(r.get('category_name') or ''),
            'assigned_area': str(r.get('assigned_area') or ''),
            'phone_number': str(r.get('phone_number') or ''),
            'aadhaar_verified': bool(r.get('aadhaar_verified', False)),
            'pan_verified': bool(r.get('pan_verified', False)),
            'driving_licence_verified': bool(r.get('driving_licence_verified', False)),
            'physical_identity_verified': bool(r.get('physical_identity_verified', False)),
            'realtime_photo_path': r.get('realtime_photo_path'),
            'verified_by_employee_id': r.get('verified_by_employee_id'),
            'verified_by_employee_name': r.get('verified_by_employee_name'),
            'workspace_status': str(r.get('workspace_status') or 'VERIFIED_BY_ONBOARDING'),
            'verified_at': _iso(r.get('verified_at')),
        }
        for r in rows
    ])


# ==========================================================
# 5. PARTNER & POSTER APP BRIDGE ENDPOINTS
# ==========================================================

@onboarding_bp.route('/api/partner/onboarding/verification-visit', methods=['GET'])
def get_partner_verification_visit():
    """Allows the Partner App to display live field/office verification case status,
    scheduled time slot, assigned verification officer, and document review remarks."""
    s = _srv()
    return s.require_auth(_get_partner_verification_visit)()


def _get_partner_verification_visit():
    s = _srv()
    PH = s.PH
    uid = str(request.user_id)
    with s.get_db() as (cursor, _):
        cursor.execute(
            f'SELECT * FROM onboarding_verification_cases WHERE partner_id = {PH} ORDER BY created_at DESC LIMIT 1',
            (uid,),
        )
        c_row = s.dict_from_row(cursor.fetchone())
        if not c_row:
            return jsonify({'success': True, 'hasCase': False})

        case_id = str(c_row['id'])
        cursor.execute(
            f'SELECT id, document_type, document_label, result, mismatch_remarks FROM onboarding_verification_documents WHERE case_id = {PH}',
            (case_id,),
        )
        docs = [s.dict_from_row(d) for d in cursor.fetchall()]

        agent_name = c_row.get('verified_by_employee_name')
        if not agent_name and c_row.get('assigned_employee_id'):
            cursor.execute(
                f'SELECT full_name FROM onboarding_employees WHERE employee_id = {PH} LIMIT 1',
                (c_row['assigned_employee_id'],),
            )
            e_row = s.dict_from_row(cursor.fetchone())
            if e_row:
                agent_name = e_row.get('full_name')

    return jsonify({
        'success': True,
        'hasCase': True,
        'caseId': case_id,
        'caseCode': c_row['case_code'],
        'status': c_row['status'],
        'visitMode': c_row['visit_mode'],
        'scheduledAt': _iso(c_row.get('scheduled_at')),
        'selectedTimeSlot': c_row.get('selected_time_slot'),
        'partnerNotified': bool(c_row.get('partner_notified', False)),
        'returnReason': c_row.get('return_reason'),
        'assignedAgentName': agent_name,
        'documents': docs,
    })


@onboarding_bp.route('/api/poster/partners/<partner_id>/verification-badge', methods=['GET'])
def get_poster_partner_verification_badge(partner_id):
    """Allows the Poster App to display verified Workmate4U Onboarding badge details for a partner."""
    s = _srv()
    PH = s.PH
    uid = str(partner_id)
    with s.get_db() as (cursor, _):
        cursor.execute(
            f'''SELECT id, name, partner_category, partner_onboarding_status,
                       physical_verification_status, kyc_status, kyc_verified_at
                FROM users WHERE id = {PH}''',
            (uid,),
        )
        u = s.dict_from_row(cursor.fetchone())
        if not u:
            return jsonify({'success': False, 'message': 'Partner not found'}), 404

        cursor.execute(
            f'''SELECT verified_by_employee_name, verified_at, aadhaar_verified, pan_verified, physical_identity_verified
                FROM onboarding_admin_workspace_records WHERE partner_id = {PH} ORDER BY verified_at DESC LIMIT 1''',
            (uid,),
        )
        ws = s.dict_from_row(cursor.fetchone())

    is_verified = (
        str(u.get('partner_onboarding_status') or '').lower() == 'verified'
        or str(u.get('physical_verification_status') or '').lower() == 'verified'
        or ws is not None
    )
    return jsonify({
        'success': True,
        'partnerId': uid,
        'partnerName': u.get('name'),
        'partnerCategory': u.get('partner_category'),
        'isVerifiedPartner': is_verified,
        'kycStatus': u.get('kyc_status') or 'none',
        'physicalVerificationStatus': u.get('physical_verification_status') or 'none',
        'verifiedByOnboarding': ws is not None,
        'verifiedByEmployeeName': (ws or {}).get('verified_by_employee_name'),
        'verifiedAt': _iso((ws or {}).get('verified_at') or u.get('kyc_verified_at')),
    })
