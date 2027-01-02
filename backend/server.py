"""
TaskEarn Backend Server - Production Ready
Flask + PostgreSQL + bcrypt + JWT + Razorpay
"""

import sys
import os
import io
import threading

# Set UTF-8 encoding for Windows console
if sys.platform == 'win32':
    sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8')
    sys.stderr = io.TextIOWrapper(sys.stderr.buffer, encoding='utf-8')

from flask import Flask, request, jsonify
from flask_cors import CORS
from socketio import Server, WSGIApp
from werkzeug.security import generate_password_hash, check_password_hash
import jwt
import datetime
import secrets
import re
import hashlib
import hmac
import json
import time
from html import escape as html_escape
from urllib.parse import urlparse

from config import get_config
from database import init_db, get_db, dict_from_row, get_placeholder

try:
    from flask_limiter import Limiter
    from flask_limiter.util import get_remote_address
    _has_limiter = True
except ImportError:
    _has_limiter = False
    print("\u26a0\ufe0f  flask-limiter not installed \u2014 rate limiting disabled")

# ========================================
# APP INITIALIZATION
# ========================================

config = get_config()
app = Flask(__name__)

# ── JSON provider: emit ISO-8601 for datetime objects ────────────────────────
# Flask 3.0's default provider serialises datetime as RFC-1123 HTTP-date
# (e.g. "Thu, 12 Jul 2026 10:30:00 GMT") which Dart's DateTime.tryParse
# cannot read, causing every task timestamp to fall back to DateTime.now().
# Overriding here ensures every jsonify() call returns proper ISO strings.
from flask.json.provider import DefaultJSONProvider as _DefaultJSONProvider

class _IsoDateJSONProvider(_DefaultJSONProvider):
    def default(self, o):
        if isinstance(o, (datetime.datetime, datetime.date)):
            return o.isoformat()
        return super().default(o)

app.json_provider_class = _IsoDateJSONProvider
app.json = _IsoDateJSONProvider(app)
# ────────────────────────────────────────────────────────────────────────────

# Rate limiter — protects auth endpoints from brute force
if _has_limiter:
    limiter = Limiter(
        get_remote_address,
        app=app,
        default_limits=[],
        storage_uri=os.environ.get('RATELIMIT_STORAGE_URL', 'memory://')
    )
else:
    limiter = None

def rate_limit(limit_string):
    """Apply rate limiting if flask-limiter is available, otherwise no-op"""
    if limiter:
        return limiter.limit(limit_string)
    return lambda f: f

# Socket.IO for real-time chat, task offers & store order alarms
# Allow '*' origins so native mobile clients (no Origin header / null Origin) never get dropped on polling->ws upgrade
socketio = Server(
    async_mode='threading',
    cors_allowed_origins='*',
    ping_timeout=120,
    ping_interval=25
)

# CORS configuration - Restrict to allowed origins
CORS(app, 
     resources={r"/api/*": {"origins": config.CORS_ORIGINS}},
     supports_credentials=True,
     allow_headers=['Content-Type', 'Authorization', 'Accept', 'X-App-Type'],
     methods=['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
     max_age=3600)

app.config['SECRET_KEY'] = config.SECRET_KEY
app.config['MAX_CONTENT_LENGTH'] = 20 * 1024 * 1024  # 20 MB — enough for two compressed KYC images

# ========================================
# ERROR HANDLERS — prevent raw tracebacks in production
# ========================================

@app.errorhandler(404)
def not_found(error):
    return jsonify({'success': False, 'message': 'Resource not found'}), 404

@app.errorhandler(405)
def method_not_allowed(error):
    return jsonify({'success': False, 'message': 'Method not allowed'}), 405

@app.errorhandler(500)
def server_error(error):
    return jsonify({'success': False, 'message': 'Internal server error'}), 500

@app.errorhandler(413)
def request_too_large(error):
    return jsonify({'success': False, 'message': 'Upload too large. Please use smaller images.'}), 413

# Add security + CORS headers to all responses
@app.after_request
def add_security_headers(response):
    """Add security and CORS headers to all responses"""
    origin = request.headers.get('Origin', '')
    allowed = [o.strip() for o in config.CORS_ORIGINS]
    if origin and origin in allowed:
        response.headers['Access-Control-Allow-Origin'] = origin
    response.headers['Access-Control-Allow-Methods'] = 'GET, POST, PUT, PATCH, DELETE, OPTIONS'
    response.headers['Access-Control-Allow-Headers'] = 'Content-Type, Authorization, Accept, X-App-Type'
    response.headers['Access-Control-Max-Age'] = '3600'
    response.headers['Access-Control-Allow-Credentials'] = 'true'
    
    # Security headers
    response.headers['X-Content-Type-Options'] = 'nosniff'
    response.headers['X-Frame-Options'] = 'DENY'
    response.headers['X-XSS-Protection'] = '1; mode=block'
    response.headers['Strict-Transport-Security'] = 'max-age=31536000; includeSubDomains'
    response.headers['Referrer-Policy'] = 'strict-origin-when-cross-origin'
    response.headers['Permissions-Policy'] = 'camera=(), microphone=(), geolocation=(self)'
    response.headers['Content-Security-Policy'] = "default-src 'none'"
    
    # Cache headers for API responses
    if request.path.startswith('/api/'):
        response.headers['Cache-Control'] = 'no-cache, no-store, must-revalidate'
        response.headers['Pragma'] = 'no-cache'
        response.headers['Expires'] = '0'
    
    return response

# Handle OPTIONS requests and CSRF origin validation
@app.before_request
def handle_preflight_and_csrf():
    """Handle preflight CORS requests and validate origin for state-changing requests"""
    if request.method == 'OPTIONS':
        response = jsonify({'success': True})
        origin = request.headers.get('Origin', '')
        allowed = [o.strip() for o in config.CORS_ORIGINS]
        if '*' in allowed or origin in allowed:
            response.headers['Access-Control-Allow-Origin'] = origin or '*'
        response.headers['Access-Control-Allow-Methods'] = 'GET, POST, PUT, PATCH, DELETE, OPTIONS'
        response.headers['Access-Control-Allow-Headers'] = 'Content-Type, Authorization, Accept, X-App-Type'
        response.headers['Access-Control-Max-Age'] = '3600'
        response.status_code = 200
        return response

    # CSRF: Validate Origin/Referer for state-changing requests
    if request.method in ('POST', 'PUT', 'DELETE', 'PATCH'):
        # Exempt server-to-server callbacks (no browser Origin)
        csrf_exempt_paths = ('/api/payments/webhook',)
        if request.path in csrf_exempt_paths:
            return None

        allowed = [o.strip() for o in config.CORS_ORIGINS]
        if '*' in allowed:
            return None

        # Check Origin header first, fall back to Referer
        origin = request.headers.get('Origin', '')
        if not origin:
            referer = request.headers.get('Referer', '')
            if referer:
                parsed = urlparse(referer)
                origin = f"{parsed.scheme}://{parsed.netloc}"

        # Same-origin requests from non-browser clients may lack Origin
        # Only reject when Origin IS present but doesn't match
        if origin and origin not in allowed:
            return jsonify({'success': False, 'message': 'Request blocked'}), 403

# Placeholder for SQL queries (%s for PostgreSQL)
PH = get_placeholder()

# ========================================
# DATABASE INITIALIZATION
# ========================================
# Run init_db() in a background thread so the server starts accepting
# requests (and passes Railway's health checks) immediately, even if the
# database is slow to accept connections on cold start.
import threading as _threading

def ensure_platform_account():
    """Create the platform system account (user_id='1') if it doesn't exist.
    This account holds company revenue (commission, platform_fee, penalty income).
    """
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f"SELECT id FROM users WHERE id = {PH}", ('1',))
            if not cursor.fetchone():
                now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                cursor.execute(f"""
                    INSERT INTO users (id, name, email, password_hash, joined_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH})
                    ON CONFLICT DO NOTHING
                """, ('1', 'Platform Account', 'platform@internal.taskern', 'PLATFORM_NO_AUTH', now))
                print("✅ Platform user account created (id='1')")
            cursor.execute(f"SELECT id FROM wallets WHERE user_id = {PH}", ('1',))
            if not cursor.fetchone():
                now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                cursor.execute(f"""
                    INSERT INTO wallets (user_id, balance, total_added, total_spent, total_earned, total_cashback, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                    ON CONFLICT DO NOTHING
                """, ('1', 0, 0, 0, 0, 0, now))
                print("✅ Platform wallet created (user_id='1')")
    except Exception as e:
        print(f"⚠️  Could not ensure platform account: {e}")

def _bg_init_db():
    try:
        print("🔄 Initializing database (background)...")
        init_db()
        _ensure_kyc_columns()
        print("✅ Database initialized successfully")
        ensure_platform_account()
    except Exception as e:
        print(f"⚠️  Error initializing database: {e}")
        print("   Database may already be initialized or connection issue")

_threading.Thread(target=_bg_init_db, daemon=True, name="db-init").start()

# ========================================
# VAPID / PUSH NOTIFICATION CONFIG
# ========================================

VAPID_PUBLIC_KEY  = os.environ.get('VAPID_PUBLIC_KEY', '')
VAPID_PRIVATE_KEY = os.environ.get('VAPID_PRIVATE_KEY', '')
VAPID_CLAIMS_EMAIL = os.environ.get('VAPID_CLAIMS_EMAIL', 'admin@workmate4u.com')


def send_push_to_user(user_id, title, body, url='/notifications.html'):
    """Send a web push notification to all subscriptions for a user.
    Silently skips if pywebpush is not installed or VAPID keys are missing."""
    if not _has_webpush or not VAPID_PRIVATE_KEY or not VAPID_PUBLIC_KEY:
        return
    try:
        with get_db() as (cursor, conn):
            cursor.execute(
                f'SELECT subscription_json FROM push_subscriptions WHERE user_id = {PH}',
                (str(user_id),)
            )
            rows = cursor.fetchall()
        stale_users = []
        for row in rows:
            sub_json = dict_from_row(row).get('subscription_json') if hasattr(row, 'keys') else row[0]
            try:
                sub = json.loads(sub_json)
                webpush(
                    subscription_info=sub,
                    data=json.dumps({'title': title, 'body': body, 'url': url}),
                    vapid_private_key=VAPID_PRIVATE_KEY,
                    vapid_claims={'sub': f'mailto:{VAPID_CLAIMS_EMAIL}'}
                )
            except WebPushException as exc:
                resp = exc.response
                if resp is not None and resp.status_code in (404, 410):
                    stale_users.append(str(user_id))
            except Exception:
                pass
        if stale_users:
            with get_db() as (cursor2, conn2):
                cursor2.execute(
                    f'DELETE FROM push_subscriptions WHERE user_id = {PH}',
                    (str(user_id),)
                )
    except Exception as e:
        print(f'[push] Error sending to user {user_id}: {e}')


# ========================================
# FCM (FIREBASE CLOUD MESSAGING) — Android/iOS push
# ========================================

_has_fcm = False
try:
    import firebase_admin
    from firebase_admin import credentials as fb_credentials
    from firebase_admin import messaging as fb_messaging

    _sa_raw = (os.environ.get('FIREBASE_SERVICE_ACCOUNT_JSON') or
                   os.environ.get('FIREBASE_SERVICE_ACCOUNT') or
                   os.environ.get('FIREBASE_CREDENTIALS') or
                   os.environ.get('GOOGLE_APPLICATION_CREDENTIALS') or '').strip()
    if _sa_raw:
        import json as _json_fcm
        if _sa_raw.startswith('{'):
            _cred = fb_credentials.Certificate(_json_fcm.loads(_sa_raw))
        elif os.path.isfile(_sa_raw):
            _cred = fb_credentials.Certificate(_sa_raw)
        else:
            _cred = None
        if _cred:
            if not firebase_admin._apps:
                firebase_admin.initialize_app(_cred)
            _has_fcm = True
            print('[FCM] Firebase Admin SDK initialized ✅')
        else:
            print('[FCM] ⚠️ FIREBASE service account credentials invalid or file path not found')
    else:
        print('[FCM] FIREBASE_SERVICE_ACCOUNT_JSON not set — FCM push disabled')
except ImportError:
    print('[FCM] firebase-admin not installed — FCM push disabled')
except Exception as _fcm_init_err:
    print(f'[FCM] Init error: {_fcm_init_err}')

_fcm_columns_ensured = False
_bio_skills_columns_ensured = False
def _run_async_bg(fn, *args, **kwargs):
    """Fire-and-forget helper so push/email I/O does not block HTTP responses."""
    def _runner():
        try:
            fn(*args, **kwargs)
        except Exception as _bg_err:
            print(f'[AsyncBG] non-fatal error: {_bg_err}')
    t = threading.Thread(target=_runner, daemon=True)
    t.start()


def _ensure_table_columns(cursor, conn, table_name, col_defs):
    """Add missing columns safely without taking AccessExclusiveLock if they already exist."""
    if PH == '%s':
        cursor.execute(
            "SELECT column_name FROM information_schema.columns WHERE table_name = %s",
            (table_name,)
        )
        existing = {
            (row['column_name'] if isinstance(row, dict) or hasattr(row, 'keys') else row[0])
            for row in cursor.fetchall()
        }
        missing = [(col, pg_type) for col, pg_type in col_defs if col not in existing]
        if not missing:
            return
        cursor.execute('SELECT pg_advisory_xact_lock(8429100)')
        for col, pg_type in missing:
            cursor.execute(f'ALTER TABLE {table_name} ADD COLUMN IF NOT EXISTS {col} {pg_type}')
        conn.commit()
    else:
        cursor.execute(f'PRAGMA table_info({table_name})')
        existing = {row[1] for row in cursor.fetchall()}
        changed = False
        for col, sqlite_type in col_defs:
            if col not in existing:
                cursor.execute(f'ALTER TABLE {table_name} ADD COLUMN {col} {sqlite_type}')
                changed = True
        if changed:
            conn.commit()


_user_location_columns_ensured = False
_google_auth_schema_ensured = False
_gender_column_ensured = False

def _ensure_user_location_columns():
    """Add last_lat / last_lng columns to users table (one-time per process)."""
    global _user_location_columns_ensured
    if _user_location_columns_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'users', [
                ('last_lat', 'FLOAT'),
                ('last_lng', 'FLOAT'),
            ])
        _user_location_columns_ensured = True
    except Exception as e:
        print(f'\u26a0\ufe0f _ensure_user_location_columns error: {e}')


def _ensure_terms_columns():
    """Add terms_accepted_at / terms_version to users (lazy migration)."""
    global _terms_columns_ensured
    if _terms_columns_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'users', [
                ('terms_accepted_at', 'TIMESTAMPTZ' if PH == '%s' else 'TEXT'),
                ('terms_version', 'TEXT'),
                ('location_tracking_consent', 'BOOLEAN DEFAULT FALSE' if PH == '%s' else 'INTEGER DEFAULT 0'),
            ])
        _terms_columns_ensured = True
    except Exception as e:
        print(f'Warning: _ensure_terms_columns error: {e}')

def _ensure_gender_column():
    """Add gender column to users table if it does not exist (one-time per process)."""
    global _gender_column_ensured
    if _gender_column_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'users', [('gender', 'VARCHAR(10)')])
        _gender_column_ensured = True
    except Exception as e:
        print(f'⚠️ _ensure_gender_column error: {e}')

def _ensure_bio_skills_columns():
    """Add bio and skills columns to users table if they do not exist (one-time per process)."""
    global _bio_skills_columns_ensured
    if _bio_skills_columns_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'users', [('bio', 'TEXT'), ('skills', 'TEXT')])
        _bio_skills_columns_ensured = True
    except Exception as e:
        print(f'⚠️ _ensure_bio_skills_columns error: {e}')

def _ensure_fcm_token_column():
    """Add fcm_token column to users table if it does not exist (one-time per process)."""
    global _fcm_columns_ensured
    if _fcm_columns_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'users', [('fcm_token', 'TEXT')])
        _fcm_columns_ensured = True
    except Exception as e:
        print(f'⚠️ _ensure_fcm_token_column error: {e}')


def send_fcm_to_user(user_id, title, body, data=None, channel='workmate4u_main', app_type=None):
    """Send an FCM push notification to the user's registered device.
    When app_type ('poster' | 'partner') is given, targets that app's token
    in push_subscriptions first so Partner alarms never ring in the Poster app.
    """
    if not _has_fcm:
        print('[FCM] ⚠️ firebase-admin not initialized — skipping push')
        return False
    _ensure_fcm_token_column()
    try:
        token = None
        with get_db() as (cursor, _):
            sess_col = _session_col_for_app(app_type or 'poster')
            try:
                if app_type in ('poster', 'partner'):
                    cursor.execute(
                        f'SELECT COALESCE({sess_col}, \'\') AS st FROM users WHERE CAST(id AS VARCHAR) = {PH} LIMIT 1',
                        (str(user_id),),
                    )
                    srow = cursor.fetchone()
                    if srow and str(dict_from_row(srow).get('st') or '').upper() == 'LOGGED_OUT':
                        print(f'[FCM] Skipped push for logged-out user_id={user_id} app_type={app_type}')
                        return False
            except Exception:
                pass
            if app_type in ('poster', 'partner'):
                try:
                    cursor.execute(
                        f'SELECT fcm_token FROM push_subscriptions WHERE user_id = {PH} AND app_type = {PH}',
                        (str(user_id), app_type),
                    )
                    sub_row = cursor.fetchone()
                    if sub_row:
                        token = dict_from_row(sub_row).get('fcm_token')
                except Exception:
                    token = None
            if not token and app_type is None:
                if PH == '%s':
                    cursor.execute('SELECT fcm_token, COALESCE(session_token, \'\') AS st FROM users WHERE id::text = %s', (str(user_id),))
                else:
                    cursor.execute(f'SELECT fcm_token, COALESCE(session_token, \'\') AS st FROM users WHERE id = {PH}', (str(user_id),))
                row = cursor.fetchone()
                if row:
                    rdict = dict_from_row(row) if hasattr(row, 'keys') else {'fcm_token': row[0], 'st': row[1]}
                    if str(rdict.get('st') or '').upper() != 'LOGGED_OUT':
                        token = rdict.get('fcm_token')
                if not token:
                    try:
                        cursor.execute(
                            f'SELECT fcm_token FROM push_subscriptions WHERE user_id = {PH} AND fcm_token IS NOT NULL AND fcm_token != \'\' ORDER BY created_at DESC LIMIT 1',
                            (str(user_id),),
                        )
                        sub_fallback = cursor.fetchone()
                        if sub_fallback:
                            token = dict_from_row(sub_fallback).get('fcm_token')
                    except Exception:
                        pass
        if not token:
            print(f'[FCM] ⚠️ No FCM token registered for user_id={user_id} app_type={app_type} — skipping push')
            return False

        # All data values must be strings for FCM data messages
        payload = {'type': data.get('type', 'general') if data else 'general',
                   'title': title, 'body': body}
        if app_type:
            payload['app_type'] = app_type
        if data:
            for k, v in data.items():
                if v is not None:
                    payload[str(k)] = str(v)

        notif_type = payload.get('type', '')
        include_native_notification = notif_type in (
            'chat', 'chat_message', 'task_accepted', 'task_completed',
            'verify_and_pay', 'payment_released', 'payment_done',
            'vehicle_verification_approved', 'vehicle_verification_rejected',
            'physical_onboarding_approved', 'physical_onboarding_rejected',
            'new_store_order', 'store_order_accepted', 'store_order_rejected',
            'order_picked_up', 'delivery_proof_uploaded',
        )

        fcm_notif = None
        android_notif = None
        aps_alert = None
        if include_native_notification:
            fcm_notif = fb_messaging.Notification(title=title, body=body)
            is_chat_notif = notif_type in ('chat', 'chat_message')
            android_notif = fb_messaging.AndroidNotification(
                channel_id=channel,
                priority='max' if channel in ('workmate4u_chat', 'workmate4u_payment', 'workmate4u_matched', 'workmate4u_store_alarm') else 'high',
                default_sound=True,
                default_vibrate_timings=True,
                click_action='FLUTTER_NOTIFICATION_CLICK',
                tag=f"chat_{payload.get('task_id', '')}_{int(time.time() * 1000)}" if is_chat_notif else None,
            )
            aps_alert = fb_messaging.ApsAlert(title=title, body=body)

        message = fb_messaging.Message(
            notification=fcm_notif,
            data=payload,
            android=fb_messaging.AndroidConfig(
                priority='high',   # FCM delivery priority — wakes up device
                notification=android_notif,
            ),
            apns=fb_messaging.APNSConfig(
                headers={'apns-priority': '10'},
                payload=fb_messaging.APNSPayload(
                    aps=fb_messaging.Aps(
                        alert=aps_alert,
                        sound='default' if include_native_notification else None,
                        content_available=True,
                    ),
                ),
            ),
            token=token,
        )
        fb_messaging.send(message)
        print(f'[FCM] ✉ "{title}" → user {user_id} (channel={channel})')
        return True
    except Exception as e:
        print(f'[FCM] Error sending to user {user_id}: {e}')
        return False


def _safe_delete_tasks(cursor, task_ids):
    """Remove all FK-referenced rows for the given task ID(s) so the caller can
    then safely DELETE FROM tasks.

    Preserves history notifications (task_posted, task_expired,
    task_cancelled_confirmation) by NULLing their task_id rather than
    deleting them — the poster keeps a record even after the task is gone.
    wallet_transactions are also NULLed (audit trail).

    Every statement runs inside its own SAVEPOINT so a single table being
    absent (e.g. in a dev environment) never aborts the whole transaction.
    """
    if not task_ids:
        return
    if isinstance(task_ids, (int, str)):
        task_ids = [task_ids]
    ids = [str(t) for t in task_ids if t is not None]
    if not ids:
        return

    # IDs come from DB queries (not user input) — safe to interpolate.
    in_clause = f"({','.join(ids)})"
    history_types = "('task_posted','task_expired','task_cancelled_confirmation')"

    if PH == '%s':
        pg_statements = [
            f"UPDATE notifications SET task_id = NULL WHERE task_id IN {in_clause} AND notification_type IN {history_types}",
            f"DELETE FROM notifications WHERE task_id IN {in_clause}",
            f"UPDATE wallet_transactions SET task_id = NULL WHERE task_id IN {in_clause}",
            f"DELETE FROM task_releases WHERE task_id IN {in_clause}",
            f"DELETE FROM reviews WHERE task_id IN {in_clause}",
            f"DELETE FROM helper_ratings WHERE task_id IN {in_clause}",
            f"DELETE FROM task_proofs WHERE task_id IN {in_clause}",
            f"DELETE FROM chat_messages WHERE task_id IN {in_clause}",
            f"DELETE FROM location_tracking WHERE task_id IN {in_clause}",
            f"DELETE FROM sos_alerts WHERE task_id IN {in_clause}",
            f"DELETE FROM payments WHERE task_id IN {in_clause}",
        ]
        blocks = "\n".join(
            f"BEGIN {stmt}; EXCEPTION WHEN undefined_table OR undefined_column THEN NULL; END;"
            for stmt in pg_statements
        )
        cursor.execute(f"DO $$ BEGIN\n{blocks}\nEND $$;")
        return

    steps = [
        # Preserve history notifications — NULL the FK ref instead of deleting
        f'UPDATE notifications SET task_id = NULL WHERE task_id IN {in_clause} AND notification_type IN {history_types}',
        # Delete all remaining task-linked notifications (no FK refs left)
        f'DELETE FROM notifications WHERE task_id IN {in_clause}',
        # Preserve wallet transaction audit trail — NULL the FK ref
        f'UPDATE wallet_transactions SET task_id = NULL WHERE task_id IN {in_clause}',
        # Delete all other FK-referencing rows
        f'DELETE FROM task_releases WHERE task_id IN {in_clause}',
        f'DELETE FROM reviews WHERE task_id IN {in_clause}',
        f'DELETE FROM helper_ratings WHERE task_id IN {in_clause}',
        f'DELETE FROM task_proofs WHERE task_id IN {in_clause}',
        f'DELETE FROM chat_messages WHERE task_id IN {in_clause}',
        f'DELETE FROM location_tracking WHERE task_id IN {in_clause}',
        f'DELETE FROM sos_alerts WHERE task_id IN {in_clause}',
        f'DELETE FROM payments WHERE task_id IN {in_clause}',
    ]
    for i, sql in enumerate(steps):
        sp = f'sp_del_{i}'
        try:
            cursor.execute(f'SAVEPOINT {sp}')
            cursor.execute(sql)
            cursor.execute(f'RELEASE SAVEPOINT {sp}')
        except Exception:
            try:
                cursor.execute(f'ROLLBACK TO SAVEPOINT {sp}')
            except Exception:
                pass


# ========================================
# HELPER FUNCTIONS
# ========================================

_suspension_columns_ensured = False
_last_cleanup_time = None  # throttle cleanup_old_tasks to at most once per 5 min
_last_user_tasks_cleanup = None  # throttle 48h cleanup in /api/user/tasks

def _ensure_suspension_columns():
    """Ensure suspension-related columns exist in the users table (one-time check per process)"""
    global _suspension_columns_ensured
    if _suspension_columns_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'users', [
                ('is_suspended', 'BOOLEAN DEFAULT FALSE' if PH == '%s' else 'BOOLEAN DEFAULT 0'),
                ('suspension_reason', 'VARCHAR(255)' if PH == '%s' else 'TEXT'),
                ('suspended_at', 'TIMESTAMP' if PH == '%s' else 'TEXT'),
                ('suspended_until', 'TIMESTAMP' if PH == '%s' else 'TEXT'),
                ('daily_releases', 'INTEGER DEFAULT 0'),
                ('daily_release_date', 'VARCHAR(20)' if PH == '%s' else 'TEXT'),
                ('is_banned', 'BOOLEAN DEFAULT FALSE' if PH == '%s' else 'BOOLEAN DEFAULT 0'),
                ('banned_reason', 'VARCHAR(255)' if PH == '%s' else 'TEXT'),
                ('banned_at', 'TIMESTAMP' if PH == '%s' else 'TEXT'),
            ])
        _suspension_columns_ensured = True
        print("✅ Suspension columns verified")
    except Exception as e:
        print(f"⚠️ _ensure_suspension_columns error: {e}")

_kyc_columns_ensured = False

_verify_columns_ensured = False
_terms_columns_ensured = False

def _ensure_verify_columns():
    """Ensure verified_at, payment_released_at, helper_final_completed_at, is_hidden columns exist in tasks table"""
    global _verify_columns_ensured
    if _verify_columns_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'tasks', [
                ('verified_at', 'TIMESTAMP' if PH == '%s' else 'TEXT'),
                ('payment_released_at', 'TIMESTAMP' if PH == '%s' else 'TEXT'),
                ('helper_final_completed_at', 'TIMESTAMP' if PH == '%s' else 'TEXT'),
                ('is_hidden', 'BOOLEAN DEFAULT FALSE' if PH == '%s' else 'INTEGER'),
                ('job_done_otp', 'TEXT'),
                ('job_done_at', 'TIMESTAMP' if PH == '%s' else 'TEXT'),
                ('job_otp_verified_at', 'TIMESTAMP' if PH == '%s' else 'TEXT'),
                ('service_reached_at', 'TIMESTAMP' if PH == '%s' else 'TEXT'),
            ])
        _verify_columns_ensured = True
        print("✅ Verify flow columns verified")
    except Exception as e:
        print(f"⚠️ _ensure_verify_columns error: {e}")


_photography_escrow_columns_ensured = False


def _ensure_photography_escrow_columns():
    """Ensure 2-stage escrow & gallery delivery columns exist on tasks table."""
    global _photography_escrow_columns_ensured
    if _photography_escrow_columns_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'tasks', [
                ('is_two_stage_escrow', 'BOOLEAN DEFAULT FALSE' if PH == '%s' else 'INTEGER DEFAULT 0'),
                ('escrow_stage', 'VARCHAR(32)' if PH == '%s' else 'TEXT'),
                ('stage1_otp', 'VARCHAR(8)' if PH == '%s' else 'TEXT'),
                ('stage1_released_at', 'TIMESTAMP' if PH == '%s' else 'TEXT'),
                ('stage1_released_amount', 'DOUBLE PRECISION DEFAULT 0' if PH == '%s' else 'REAL DEFAULT 0'),
                ('stage1_partner_net', 'DOUBLE PRECISION DEFAULT 0' if PH == '%s' else 'REAL DEFAULT 0'),
                ('stage2_partner_net', 'DOUBLE PRECISION DEFAULT 0' if PH == '%s' else 'REAL DEFAULT 0'),
                ('gallery_link', 'TEXT'),
                ('gallery_submitted_at', 'TIMESTAMP' if PH == '%s' else 'TEXT'),
            ])
        _photography_escrow_columns_ensured = True
    except Exception as e:
        print(f"⚠️ _ensure_photography_escrow_columns error: {e}")


def _is_photography_category(category):
    c = str(category or '').strip().lower().replace('-', '_').replace(' ', '_')
    return c in ('photography', 'photo')


_care_service_columns_ensured = False


def _ensure_care_service_columns():
    """Ensure Care Services metadata columns exist on tasks table."""
    global _care_service_columns_ensured
    if _care_service_columns_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'tasks', [
                ('care_details', 'TEXT'),
                ('emergency_contact', 'VARCHAR(32)' if PH == '%s' else 'TEXT'),
                ('care_logs', 'TEXT'),
            ])
        _care_service_columns_ensured = True
    except Exception as e:
        print(f"⚠️ _ensure_care_service_columns error: {e}")


def _parse_care_json(raw, default=None):
    if raw is None or raw == '':
        return default
    if isinstance(raw, (dict, list)):
        return raw
    try:
        import json as _cj
        return _cj.loads(raw)
    except Exception:
        return default


def _is_care_category(category):
    c = str(category or '').strip().lower().replace('-', '_').replace(' ', '_')
    return c in ('child_care', 'elder_care', 'pet_care', 'care_services', 'care')


def calculate_helper_commission(category, total_task_value):
    """Return (effective_rate, commission_amount, tier_label) inclusive of GST.

    - Grocery & Shopping: 10%
    - Photography:
        * <= ₹3,000: 12%
        * ₹3,001 – ₹10,000: 9%
        * > ₹10,000: 7% capped at ₹1,200 max
    - All other categories: 12%
    """
    val = float(total_task_value or 0)
    if val <= 0:
        return 0.0, 0.0, '0%'
    cat_norm = str(category or '').strip().lower()
    if cat_norm in (
        'grocery', 'groceries', 'shopping',
        'vegetable_shop', 'vegetables', 'dairy', 'milk',
        'clothing', 'apparel', 'bakery', 'supermarket',
    ):
        amt = round(val * 0.10, 2)
        return 0.10, amt, '10%'
    if _is_photography_category(cat_norm):
        if val <= 3000.0:
            amt = round(val * 0.12, 2)
            return 0.12, amt, '12%'
        if val <= 10000.0:
            amt = round(val * 0.09, 2)
            return 0.09, amt, '9%'
        raw = val * 0.07
        amt = round(min(raw, 1200.0), 2)
        eff_rate = amt / val
        label = '7% (capped ₹1,200)' if raw > 1200.0 else '7%'
        return eff_rate, amt, label
    if _is_care_category(cat_norm):
        if val <= 1500.0:
            amt = round(val * 0.12, 2)
            return 0.12, amt, '12%'
        raw = val * 0.10
        amt = round(min(raw, 250.0), 2)
        eff_rate = amt / val
        label = '10% (capped ₹250)' if raw > 250.0 else '10%'
        return eff_rate, amt, label
    amt = round(val * 0.12, 2)
    return 0.12, amt, '12%'


def _ensure_helper_ratings_review():
    """Ensure all optional columns exist in helper_ratings table"""
    EXTRA_COLS = [
        ('review',        'TEXT'),
        ('task_title',    'TEXT'),
        ('punctuality',   'INTEGER'),
        ('communication', 'INTEGER'),
        ('quality',       'INTEGER'),
    ]
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'helper_ratings', EXTRA_COLS)
    except Exception as e:
        print(f"⚠️ _ensure_helper_ratings_review: {e}")


def _ensure_kyc_columns():
    """Ensure kyc_document_image_back column exists in users table (one-time per process)"""
    global _kyc_columns_ensured
    if _kyc_columns_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'users', [
                ('kyc_document_image_back', 'TEXT'),
                ('kyc_document_image_hash', 'TEXT'),
                ('kyc_flag_reason', 'TEXT'),
                ('kyc_acknowledged_at', 'TIMESTAMP'),
                ('kyc_rejected_at', 'TIMESTAMP'),
                ('kyc_app_scope', 'VARCHAR(20)'),
            ])
        _kyc_columns_ensured = True
        print("✅ KYC columns verified")
    except Exception as e:
        print(f"⚠️ _ensure_kyc_columns error: {e}")


_completion_proof_column_ensured = False

def _ensure_completion_proof_column():
    """Ensure completion_proof column exists in tasks table (idempotent)."""
    global _completion_proof_column_ensured
    if _completion_proof_column_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            _ensure_table_columns(cursor, conn, 'tasks', [
                ('completion_proof', 'TEXT'),
                ('deliverable_file_name', 'TEXT'),
                ('deliverable_url', 'TEXT'),
                ('deliverable_note', 'TEXT'),
                ('revision_note', 'TEXT'),
                ('revision_count', 'INTEGER DEFAULT 0'),
                ('max_revisions', 'INTEGER DEFAULT 5'),
            ])
        _completion_proof_column_ensured = True
        print("✅ completion_proof column verified")
    except Exception as e:
        print(f"⚠️ _ensure_completion_proof_column error: {e}")


_applications_tables_ensured = False

def _ensure_applications_tables():
    """Ensure task_applications table and users portfolio columns exist (idempotent)."""
    global _applications_tables_ensured
    if _applications_tables_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            if config.USE_POSTGRES:
                cursor.execute('''
                    CREATE TABLE IF NOT EXISTS task_applications (
                        id SERIAL PRIMARY KEY,
                        task_id INTEGER NOT NULL,
                        partner_id VARCHAR(64) NOT NULL,
                        proposal_note TEXT,
                        delivery_timeline VARCHAR(80),
                        portfolio_url TEXT,
                        portfolio_samples TEXT,
                        status VARCHAR(30) DEFAULT 'pending',
                        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
                        UNIQUE(task_id, partner_id)
                    )
                ''')
            else:
                cursor.execute('''
                    CREATE TABLE IF NOT EXISTS task_applications (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        task_id INTEGER NOT NULL,
                        partner_id TEXT NOT NULL,
                        proposal_note TEXT,
                        delivery_timeline TEXT,
                        portfolio_url TEXT,
                        portfolio_samples TEXT,
                        status TEXT DEFAULT 'pending',
                        created_at TEXT DEFAULT CURRENT_TIMESTAMP,
                        UNIQUE(task_id, partner_id)
                    )
                ''')
            _ensure_table_columns(cursor, conn, 'users', [
                ('portfolio_bio', 'TEXT'),
                ('portfolio_url', 'TEXT'),
                ('portfolio_samples', 'TEXT'),
            ])
            conn.commit()
        _applications_tables_ensured = True
    except Exception as e:
        print(f"⚠️ _ensure_applications_tables error: {e}")


_FREELANCER_APPLY_CATS = {
    'freelancer',
    'graphic_design',
    'web_app_tech',
    'video_audio_editing',
    'photography',
    'drawing',
    'event_help',
    'data_entry',
    'tech_support',
}


def _is_freelancer_apply_category(cat):
    return str(cat or '').strip().lower() in _FREELANCER_APPLY_CATS


def _get_applicants_meta(cursor, task_ids, user_id=None):
    """Batch-fetch applicants_count and has_applied for a list of task IDs."""
    meta = {}
    if not task_ids:
        return meta
    try:
        _ensure_applications_tables()
        clean_ids = [int(tid) for tid in task_ids if str(tid).isdigit()]
        if not clean_ids:
            return meta
        placeholders = ','.join([PH] * len(clean_ids))
        cursor.execute(f'''
            SELECT task_id,
                   COUNT(*) AS cnt,
                   MAX(CASE WHEN CAST(partner_id AS VARCHAR) = {PH} THEN 1 ELSE 0 END) AS applied
            FROM task_applications
            WHERE task_id IN ({placeholders})
              AND LOWER(COALESCE(status, 'pending')) NOT IN ('withdrawn', 'rejected')
            GROUP BY task_id
        ''', [str(user_id or '')] + clean_ids)
        for r in (cursor.fetchall() or []):
            rd = dict_from_row(r)
            meta[str(rd['task_id'])] = (
                int(rd.get('cnt') or 0),
                bool(rd.get('applied')),
            )
    except Exception:
        pass
    return meta


# ==========================================================
# KYC validation helpers (anti-fraud)
# ==========================================================

# Verhoeff algorithm tables for Aadhaar checksum (UIDAI standard)
_VERHOEFF_D = [
    [0,1,2,3,4,5,6,7,8,9],
    [1,2,3,4,0,6,7,8,9,5],
    [2,3,4,0,1,7,8,9,5,6],
    [3,4,0,1,2,8,9,5,6,7],
    [4,0,1,2,3,9,5,6,7,8],
    [5,9,8,7,6,0,4,3,2,1],
    [6,5,9,8,7,1,0,4,3,2],
    [7,6,5,9,8,2,1,0,4,3],
    [8,7,6,5,9,3,2,1,0,4],
    [9,8,7,6,5,4,3,2,1,0],
]
_VERHOEFF_P = [
    [0,1,2,3,4,5,6,7,8,9],
    [1,5,7,6,2,8,3,0,9,4],
    [5,8,0,3,7,9,6,1,4,2],
    [8,9,1,6,0,4,3,5,2,7],
    [9,4,5,3,1,2,6,8,7,0],
    [4,2,8,6,5,7,3,9,0,1],
    [2,7,9,3,8,0,6,4,1,5],
    [7,0,4,6,9,1,3,2,5,8],
]

def _aadhaar_verhoeff_valid(num_str):
    """Verify a 12-digit Aadhaar number against the Verhoeff checksum used by UIDAI."""
    try:
        if not num_str or len(num_str) != 12 or not num_str.isdigit():
            return False
        c = 0
        for i, ch in enumerate(reversed(num_str)):
            c = _VERHOEFF_D[c][_VERHOEFF_P[i % 8][int(ch)]]
        return c == 0
    except Exception:
        return False


def _kyc_image_quality_check(b64_image):
    """Best-effort image quality check. Returns (ok, reason).
    ok=True means image looks usable. ok=False means flag for admin review (NOT reject).
    Uses PIL if available; if PIL is missing, accepts the image silently.
    """
    try:
        import base64, io
        # Strip data URL prefix
        s = b64_image or ''
        if ',' in s and s.startswith('data:'):
            s = s.split(',', 1)[1]
        try:
            raw = base64.b64decode(s, validate=False)
        except Exception:
            return False, 'Image could not be decoded'
        if len(raw) < 5_000:
            return False, 'Image is too small / low-quality (likely a screenshot)'
        try:
            from PIL import Image  # type: ignore
            img = Image.open(io.BytesIO(raw))
            w, h = img.size
            if w < 400 or h < 250:
                return False, f'Image resolution too low ({w}x{h}); likely a screen photo'
            return True, ''
        except Exception:
            # Pillow not installed — skip dimension check, still accept
            return True, ''
    except Exception:
        return True, ''


def _hash_kyc_image(b64_image):
    """Return SHA-256 hex of the decoded image bytes (used to detect the same Aadhaar/PAN scan re-uploaded by another user)."""
    try:
        import base64, hashlib
        s = b64_image or ''
        if ',' in s and s.startswith('data:'):
            s = s.split(',', 1)[1]
        raw = base64.b64decode(s, validate=False)
        if len(raw) < 1000:
            return None
        return hashlib.sha256(raw).hexdigest()
    except Exception:
        return None


def _configure_pytesseract():
    import shutil
    import pytesseract
    cmd = shutil.which('tesseract')
    if not cmd:
        for cand in ('/usr/bin/tesseract', '/usr/local/bin/tesseract', r'C:\Program Files\Tesseract-OCR\tesseract.exe'):
            if os.path.exists(cand):
                cmd = cand
                break
    if cmd:
        pytesseract.pytesseract.tesseract_cmd = cmd
    return pytesseract


_OCR_TEXT_CACHE = {}
_OCR_CACHE_LOCK = _threading.Lock()


def _extract_ocr_text_variants(b64_image, target_key=None, target_num=''):
    """Run bounded multi-orientation OCR with caching so IDs scan in <6s."""
    import base64, hashlib, io, time
    pytesseract = _configure_pytesseract()
    from PIL import Image, ImageEnhance, ImageFilter, ImageOps

    s = str(b64_image or '')
    if ',' in s:
        s = s.split(',', 1)[1]
    raw = base64.b64decode(s, validate=False)
    norm_target = re.sub(r'[\s\-]+', '', str(target_num or '').upper())
    cache_key = f"{hashlib.sha256(raw).hexdigest()}:{target_key or ''}:{norm_target}"
    now_ts = time.time()
    with _OCR_CACHE_LOCK:
        cached = _OCR_TEXT_CACHE.get(cache_key)
        if cached and (now_ts - cached[0]) < 300.0:
            return cached[1]

    img = Image.open(io.BytesIO(raw)).convert('RGB')
    w, h = img.size
    if w > 1200:
        scale = 1200.0 / w
        img = img.resize((1200, max(1, int(h * scale))), Image.LANCZOS)
    elif w < 900:
        scale = 900.0 / max(w, 1)
        img = img.resize((900, max(1, int(h * scale))), Image.LANCZOS)

    texts = []
    deadline = time.monotonic() + 6.0

    def _has_target_hit(chunk_text):
        if not chunk_text:
            return False
        up = chunk_text.upper()
        cl = re.sub(r'[\s\-\.\n]+', '', up)
        if norm_target and norm_target in cl:
            return True
        if target_key == 'pan' and re.search(r'(?<![A-Z0-9])[A-Z]{3}[ABCFGHLJPT][A-Z][0-9]{4}[A-Z](?![A-Z0-9])', up):
            return True
        if target_key == 'aadhaar':
            digs = re.sub(r'[^0-9]', '', up)
            if any(_aadhaar_verhoeff_valid(m) for m in re.findall(r'\d{12}', digs)):
                return True
        if target_key == 'driving_license' and re.search(r'[A-Z]{2}[0-9]{2}[0-9A-Z]{6,13}', cl):
            return True
        return False

    # Pass 1 & 2: upright orientation first (covers ~95% of captures in <2s)
    gray0 = ImageOps.autocontrast(img.convert('L'))
    sharp0 = ImageEnhance.Contrast(gray0).enhance(2.0).filter(ImageFilter.SHARPEN)
    bin0 = gray0.point(lambda p: 255 if p > 140 else 0)
    for img_variant, psm in ((sharp0, '--psm 6 --oem 3'), (bin0, '--psm 11 --oem 3')):
        if time.monotonic() >= deadline:
            break
        try:
            txt = pytesseract.image_to_string(img_variant, config=psm, timeout=3)
            if txt and txt.strip():
                texts.append(txt)
                if _has_target_hit('\n'.join(texts)):
                    break
        except Exception:
            pass

    # Pass 3: try 90 / 270 rotation only if upright pass got little text and budget remains
    joined = '\n'.join(texts)
    if not _has_target_hit(joined) and len(re.sub(r'\s+', '', joined)) < 35:
        for angle in (90, 270):
            if time.monotonic() >= deadline:
                break
            cand = img.rotate(angle, expand=True)
            gray_r = ImageOps.autocontrast(cand.convert('L'))
            sharp_r = ImageEnhance.Contrast(gray_r).enhance(2.0).filter(ImageFilter.SHARPEN)
            try:
                txt = pytesseract.image_to_string(sharp_r, config='--psm 6 --oem 3', timeout=2)
                if txt and txt.strip():
                    texts.append(txt)
                    if _has_target_hit('\n'.join(texts)):
                        break
            except Exception:
                pass
        joined = '\n'.join(texts)

    with _OCR_CACHE_LOCK:
        if len(_OCR_TEXT_CACHE) >= 64:
            _OCR_TEXT_CACHE.clear()
        _OCR_TEXT_CACHE[cache_key] = (time.time(), joined)
    return joined


def _ocr_extract_document_number(b64_image, doc_type):
    """Extract document number from image via OCR. Returns (number|None, status).
    status: 'matched'|'extracted'|'none'|'unavailable'
    """
    try:
        key = _normalize_doc_type_key(doc_type)
        text = _extract_ocr_text_variants(b64_image, target_key=key)
        clean = re.sub(r'[\s\-\.\n]+', '', text.upper())

        if key == 'pan':
            matches = re.findall(r'(?<![A-Z0-9])[A-Z]{3}[ABCFGHLJPT][A-Z][0-9]{4}[A-Z](?![A-Z0-9])', text.upper())
        elif key == 'aadhaar':
            digits_only = re.sub(r'[^0-9]', '', text)
            matches = [m for m in re.findall(r'\d{12}', digits_only) if _aadhaar_verhoeff_valid(m)]
            if not matches:
                matches = re.findall(r'\d{12}', digits_only)
        elif key == 'driving_license':
            matches = re.findall(r'[A-Z]{2}[0-9]{2}[0-9A-Z]{6,13}', clean)
        else:
            matches = []

        return (matches[0], 'extracted') if matches else (None, 'none')
    except ImportError:
        return None, 'unavailable'
    except Exception as e:
        print(f'[KYC OCR] error: {e}')
        return None, 'unavailable'


def _normalize_doc_type_key(doc_type):
    dt = (doc_type or '').strip().lower()
    if 'voter' in dt or 'epic' in dt:
        return 'unsupported_voter'
    if 'pan' in dt:
        return 'pan'
    if 'aadhaar' in dt or 'aadhar' in dt:
        return 'aadhaar'
    if 'driving' in dt or dt == 'dl':
        return 'driving_license'
    return dt or 'aadhaar'


def _validate_gov_id_format(doc_type, raw_number):
    """Strict Indian ID number format validator (PAN, Aadhaar Verhoeff, DL). Voter ID removed."""
    import re
    norm = re.sub(r'[\s\-]+', '', (raw_number or '').strip().upper())
    key = _normalize_doc_type_key(doc_type)
    if key == 'unsupported_voter':
        return False, norm, 'Voter ID is not accepted. Please use Aadhaar Card and PAN Card.'
    if not norm:
        return False, norm, 'Document number is required.'
    if key == 'pan':
        if re.match(r'^\d{12}$', norm):
            return False, norm, 'Looks like a 12-digit Aadhaar number. Enter a valid 10-character PAN (e.g., ABCDE1234F).'
        if not re.match(r'^[A-Z]{5}[0-9]{4}[A-Z]$', norm):
            return False, norm, 'Invalid PAN format. Must be 5 letters + 4 digits + 1 letter (e.g., ABCDE1234F).'
        return True, norm, None
    if key == 'aadhaar':
        if re.match(r'^[A-Z]{5}[0-9]{4}[A-Z]$', norm):
            return False, norm, 'Looks like a PAN number. Enter your 12-digit Aadhaar number.'
        if not re.match(r'^\d{12}$', norm):
            return False, norm, 'Aadhaar must be exactly 12 digits.'
        if len(set(norm)) == 1 or not _aadhaar_verhoeff_valid(norm):
            return False, norm, 'Invalid Aadhaar number (UIDAI checksum failed). Please verify and re-enter.'
        return True, norm, None
    if key == 'driving_license':
        if len(norm) < 10 or not re.match(r'^[A-Z]{2}[0-9]{2}[0-9A-Z]{6,13}$', norm):
            return False, norm, 'Invalid Driving License format (e.g., MH1220190012345).'
        return True, norm, None
    return (len(norm) >= 6, norm, None if len(norm) >= 6 else 'Invalid document number.')


def _scan_and_verify_document_image(b64_image, expected_type, expected_number=''):
    """Scan uploaded document with OCR and cross-check document type & number."""
    import re
    key = _normalize_doc_type_key(expected_type)
    if key == 'unsupported_voter':
        return {'ok': False, 'mismatch': True, 'ocrStatus': 'unsupported', 'detectedType': None, 'detectedNumber': None, 'note': 'Voter ID is not accepted. Submit Aadhaar Card and PAN Card.'}
    norm_num = re.sub(r'[\s\-]+', '', (expected_number or '').strip().upper())
    q_ok, q_reason = _kyc_image_quality_check(b64_image)
    if not b64_image or not str(b64_image).strip():
        return {'ok': False, 'mismatch': True, 'ocrStatus': 'missing', 'detectedType': None, 'detectedNumber': None, 'note': 'Document image is required.'}
    if not q_ok and 'could not be decoded' in (q_reason or '').lower():
        return {'ok': False, 'mismatch': True, 'ocrStatus': 'invalid_image', 'detectedType': None, 'detectedNumber': None, 'note': q_reason}

    detected_type = None
    detected_num = None
    ocr_status = 'quality_ok' if q_ok else 'low_quality'
    note = q_reason or ''

    try:
        text = _extract_ocr_text_variants(b64_image, target_key=key, target_num=norm_num)
        upper = text.upper()
        clean = re.sub(r'[\s\-\.\n]+', '', upper)

        # Match PAN strictly at token boundaries (never glue across spaces like INDIA1995M)
        pan_hits = re.findall(
            r'(?<![A-Z0-9])[A-Z]{3}[ABCFGHLJPT][A-Z][0-9]{4}[A-Z](?![A-Z0-9])',
            upper,
        )
        aadhaar_spaced_hits = [
            re.sub(r'\D', '', m)
            for m in re.findall(r'\b\d{4}[\s\-]?\d{4}[\s\-]?\d{4}\b', upper)
        ]
        aadhaar_digits = re.sub(r'[^0-9]', '', upper)
        aadhaar_seq_hits = re.findall(r'\d{12}', aadhaar_digits)
        aadhaar_hits = []
        for cand_a in aadhaar_spaced_hits + aadhaar_seq_hits:
            if len(cand_a) == 12 and _aadhaar_verhoeff_valid(cand_a) and cand_a not in aadhaar_hits:
                aadhaar_hits.append(cand_a)
        dl_hits = re.findall(r'[A-Z]{2}[0-9]{2}[0-9A-Z]{6,13}', clean)

        has_pan_kw = (
            'INCOMETAX' in clean
            or 'PERMANENTACCOUNTNUMBER' in clean
            or 'INCOME TAX' in upper
            or bool(re.search(r'\bPAN\s*CARD\b|\bE-?PAN\b', upper))
        )
        has_aadhaar_kw = (
            'AADHAAR' in clean
            or 'AADHAR' in clean
            or 'UIDAI' in clean
            or 'UNIQUEIDENTIFICATION' in clean
            or ('MERA' in clean and 'PEHCHAN' in clean)
            or bool(re.search(r'\bVID\s*:?\s*\d{4}', upper))
        )
        has_dl_kw = ('DRIVINGLICEN' in clean or 'INDIANUNION' in clean)

        if has_pan_kw:
            detected_type = 'pan'
            detected_num = pan_hits[0] if pan_hits else None
        elif has_aadhaar_kw or (aadhaar_hits and not has_dl_kw):
            detected_type = 'aadhaar'
            detected_num = aadhaar_hits[0] if aadhaar_hits else None
        elif pan_hits and not has_dl_kw:
            detected_type = 'pan'
            detected_num = pan_hits[0]
        elif has_dl_kw or (dl_hits and key == 'driving_license'):
            detected_type = 'driving_license'
            detected_num = dl_hits[0] if dl_hits else None

        if detected_type and detected_type != key:
            label_map = {'pan': 'a PAN Card', 'aadhaar': 'an Aadhaar Card', 'driving_license': 'a Driving License'}
            msg = f'Uploaded image appears to be {label_map.get(detected_type, detected_type)}, not {label_map.get(key, key)}. Please upload the correct document.'
            return {
                'ok': False,
                'mismatch': True,
                'ocrStatus': 'type_mismatch',
                'detectedType': detected_type,
                'detectedNumber': detected_num,
                'note': msg,
            }

        hits_for_expected = pan_hits if key == 'pan' else (
            aadhaar_hits if key == 'aadhaar' else (dl_hits if key == 'driving_license' else [])
        )
        if hits_for_expected and norm_num:
            if norm_num in hits_for_expected:
                return {
                    'ok': True,
                    'mismatch': False,
                    'ocrStatus': 'matched',
                    'detectedType': key,
                    'detectedNumber': norm_num,
                    'note': 'Document type and number matched. Sent for Admin review.',
                }
            # Allow a single-character OCR lookalike confusion (e.g. J vs U, O vs 0, S vs 5)
            # and route to Admin manual verification instead of blocking valid cards.
            _lookalike_groups = (
                'JU', 'OQ0D', 'IL1T', 'S5', 'B83', 'Z2', 'G6C', 'EF', 'PRF', 'MNW', 'VY', 'KX', 'A4',
            )

            def _single_ocr_confusable(a, b):
                if len(a) != len(b) or len(a) < 8:
                    return False
                diffs = [(ca, cb) for ca, cb in zip(a, b) if ca != cb]
                if len(diffs) != 1:
                    return False
                ca, cb = diffs[0]
                return any(ca in grp and cb in grp for grp in _lookalike_groups)

            if any(_single_ocr_confusable(norm_num, h) for h in hits_for_expected):
                return {
                    'ok': True,
                    'mismatch': False,
                    'ocrStatus': 'matched_fuzzy',
                    'detectedType': key,
                    'detectedNumber': norm_num,
                    'note': 'Document verified (minor OCR character tolerance) and sent for Admin review.',
                }
            detected_num = hits_for_expected[0]
            return {
                'ok': False,
                'mismatch': True,
                'ocrStatus': 'number_mismatch',
                'detectedType': detected_type or key,
                'detectedNumber': detected_num,
                'note': f'Entered number ({norm_num}) does not match scanned number on document ({detected_num}). Please check the card or number.',
            }

        ocr_status = 'verified_text' if detected_type == key else ('unreadable' if not clean else 'pending_manual_ocr')
    except ImportError:
        ocr_status = 'unavailable_server_ocr'
    except Exception as e:
        print(f'[DOC SCAN] error: {e}')
        ocr_status = 'unavailable_server_ocr'

    return {
        'ok': True,
        'mismatch': False,
        'ocrStatus': ocr_status,
        'detectedType': detected_type,
        'detectedNumber': detected_num,
        'note': note or 'Document ready for admin verification.',
    }


def _normalize_phone_10(raw):
    digits = re.sub(r'\D', '', str(raw or ''))
    if len(digits) > 10 and digits.startswith('91'):
        digits = digits[2:]
    if len(digits) > 10:
        digits = digits[-10:]
    return digits if len(digits) == 10 else ''


def _check_identity_duplicates(
    cursor,
    exclude_uid=None,
    phone='',
    aadhaar_number='',
    pan_number='',
    email='',
    app_type=None,
    target_category=None,
    check_phone=True,
):
    """Enforce account identity uniqueness:
    - Poster app: max 1 Poster account per Aadhaar/PAN/phone.
    - Partner app: same Aadhaar & PAN may be used once per Partner category
      (delivery, home, repair, store), blocking a duplicate account in the same category.
    """
    if not _kyc_columns_ensured:
        _ensure_kyc_columns()
    ex = str(exclude_uid) if exclude_uid else None
    scope_app = (app_type or 'poster').strip().lower()
    if scope_app not in ('poster', 'partner'):
        scope_app = 'poster'
    scope_cat = (target_category or '').strip().lower()

    def _is_active_partner_row(r):
        pcat = str(r.get('partner_category') or '').strip().lower()
        pstat = str(r.get('partner_onboarding_status') or 'none').strip().lower()
        return pcat, pstat in (
            'pending', 'verified', 'approved', 'new request',
            'under review', 'in_progress', 'submitted', 'scheduled', 'final_review',
        )

    def _is_poster_conflict_row(r):
        kstat = str(r.get('kyc_status') or 'none').strip().lower()
        if kstat not in ('pending', 'verified', 'approved'):
            return False
        scope = str(r.get('kyc_app_scope') or '').strip().lower()
        if scope in ('poster', 'both'):
            return True
        if scope == 'partner':
            return False
        # Legacy rows without kyc_app_scope: treat rows without partner_category as Poster
        return not str(r.get('partner_category') or '').strip()

    clean_email = str(email or '').strip().lower()
    if clean_email and scope_app == 'partner' and scope_cat:
        if ex:
            cursor.execute(
                f"""SELECT u.id, u.partner_category, u.partner_onboarding_status,
                           MAX(ps.id) AS store_id
                    FROM users u
                    LEFT JOIN partner_stores ps ON CAST(ps.owner_partner_id AS VARCHAR) = CAST(u.id AS VARCHAR)
                    WHERE LOWER(TRIM(COALESCE(u.email, ''))) = {PH}
                      AND CAST(u.id AS VARCHAR) != {PH}
                    GROUP BY u.id, u.partner_category, u.partner_onboarding_status""",
                (clean_email, ex),
            )
        else:
            cursor.execute(
                f"""SELECT u.id, u.partner_category, u.partner_onboarding_status,
                           MAX(ps.id) AS store_id
                    FROM users u
                    LEFT JOIN partner_stores ps ON CAST(ps.owner_partner_id AS VARCHAR) = CAST(u.id AS VARCHAR)
                    WHERE LOWER(TRIM(COALESCE(u.email, ''))) = {PH}
                    GROUP BY u.id, u.partner_category, u.partner_onboarding_status""",
                (clean_email,),
            )
        for raw_er in (cursor.fetchall() or []):
            er = dict_from_row(raw_er)
            pcat, pactive = _is_active_partner_row(er)
            has_store = bool(er.get('store_id'))
            if (pcat == scope_cat and pactive) or (scope_cat == 'store' and has_store):
                return False, (
                    f'An account with this email already exists in the {scope_cat.title()} Partner category. '
                    'Please sign in to your existing account.'
                )

    p10 = _normalize_phone_10(phone) if check_phone else ''
    if p10:
        if ex:
            cursor.execute(
                f"""SELECT id, partner_category, partner_onboarding_status, kyc_app_scope, kyc_status
                    FROM users
                    WHERE RIGHT(REGEXP_REPLACE(COALESCE(phone, ''), '[^0-9]', '', 'g'), 10) = {PH}
                      AND CAST(id AS VARCHAR) != {PH}""",
                (p10, ex),
            )
        else:
            cursor.execute(
                f"""SELECT id, partner_category, partner_onboarding_status, kyc_app_scope, kyc_status
                    FROM users
                    WHERE RIGHT(REGEXP_REPLACE(COALESCE(phone, ''), '[^0-9]', '', 'g'), 10) = {PH}""",
                (p10,),
            )
        for raw_r in (cursor.fetchall() or []):
            r = dict_from_row(raw_r)
            pcat, pactive = _is_active_partner_row(r)
            if scope_app == 'poster':
                if not pcat or str(r.get('kyc_app_scope') or '').lower() in ('poster', 'both'):
                    return False, 'A Poster account with this mobile number already exists.'
            elif scope_cat and pcat == scope_cat and pactive:
                return False, f'An account with this mobile number already exists in the {scope_cat.title()} Partner category.'

    def _check_gov_doc_duplicate(doc_clean, doc_label, user_col, phy_col):
        if not doc_clean:
            return None
        params = [doc_clean, doc_clean]
        excl_u = f" AND CAST(id AS VARCHAR) != {PH}" if ex else ""
        if ex:
            params.append(ex)
        cursor.execute(
            f"""SELECT id, partner_category, partner_onboarding_status, kyc_status, kyc_app_scope
                FROM users
                WHERE (UPPER(REPLACE(COALESCE({user_col}, ''), ' ', '')) = {PH}
                       OR UPPER(REPLACE(COALESCE(kyc_document_number, ''), ' ', '')) = {PH}){excl_u}""",
            tuple(params),
        )
        for raw_r in (cursor.fetchall() or []):
            r = dict_from_row(raw_r)
            if scope_app == 'poster':
                if _is_poster_conflict_row(r):
                    return f'This {doc_label} number is already linked to a Poster account.'
            else:
                pcat, pactive = _is_active_partner_row(r)
                if scope_cat:
                    if pcat == scope_cat and pactive:
                        return (
                            f'This {doc_label} number is already used in the '
                            f'{scope_cat.title()} Partner category. You can use the same Aadhaar & PAN once per Partner category.'
                        )
                elif pactive and pcat:
                    return f'This {doc_label} number is already linked to another Partner account ({pcat.title()}).'

        if scope_app == 'partner':
            try:
                p2 = [doc_clean, doc_clean] + ([ex] if ex else [])
                ex2 = f" AND CAST(user_id AS VARCHAR) != {PH}" if ex else ""
                cat_clause = ""
                if scope_cat:
                    cat_clause = f" AND LOWER(COALESCE(partner_category, '')) = {PH}"
                    p2.append(scope_cat)
                cursor.execute(
                    f"""SELECT id FROM physical_onboarding_requests
                        WHERE status NOT IN ('rejected', 'cancelled')
                          AND (UPPER(REPLACE(COALESCE({phy_col}, ''), ' ', '')) = {PH}
                               OR UPPER(REPLACE(COALESCE(govt_id_number, ''), ' ', '')) = {PH}){ex2}{cat_clause}
                        LIMIT 1""",
                    tuple(p2),
                )
                if cursor.fetchone():
                    cat_lbl = f'{scope_cat.title()} ' if scope_cat else ''
                    return f'This {doc_label} number is already registered in the {cat_lbl}Partner category.'
            except Exception:
                pass
        return None

    a_clean = re.sub(r'[\s\-]+', '', str(aadhaar_number or '').upper())
    a_err = _check_gov_doc_duplicate(a_clean, 'Aadhaar Card', 'aadhaar_number', 'aadhaar_number')
    if a_err:
        return False, a_err

    p_clean = re.sub(r'[\s\-]+', '', str(pan_number or '').upper())
    p_err = _check_gov_doc_duplicate(p_clean, 'PAN Card', 'pan_number', 'pan_number')
    if p_err:
        return False, p_err

    return True, None


def generate_user_id():
    """Generate unique user ID"""
    import time
    timestamp = hex(int(time.time() * 1000))[2:].upper()
    random_part = secrets.token_hex(3).upper()
    return f"TE{timestamp}{random_part}"


def _extract_app_type(data=None):
    """Extract normalized app_type ('poster' | 'partner') from request body, header, or query."""
    raw = None
    if isinstance(data, dict):
        raw = data.get('appType') or data.get('app_type')
    if not raw:
        raw = request.headers.get('X-App-Type') or request.args.get('app_type')
    val = str(raw or 'poster').strip().lower()
    return 'partner' if val == 'partner' else 'poster'


def _ensure_role_profile(user_id, app_type, display_name=None):
    """Ensure poster_profiles or partner_profiles + role-scoped wallet exist for user."""
    wallet_role = 'partner' if app_type == 'partner' else 'poster'
    try:
        with get_db() as (cursor, conn):
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            if app_type == 'partner':
                cursor.execute(
                    f'''
                    INSERT INTO partner_profiles (user_id, display_name, created_at)
                    VALUES ({PH}, {PH}, {PH})
                    ON CONFLICT (user_id) DO NOTHING
                    ''',
                    (str(user_id), display_name, now),
                )
            else:
                cursor.execute(
                    f'''
                    INSERT INTO poster_profiles (user_id, display_name, created_at)
                    VALUES ({PH}, {PH}, {PH})
                    ON CONFLICT (user_id) DO NOTHING
                    ''',
                    (str(user_id), display_name, now),
                )
            conn.commit()
    except Exception as e:
        print(f'[Profile] _ensure_role_profile warning: {e}')
    try:
        get_or_create_wallet(user_id, wallet_role=wallet_role)
    except Exception as e:
        print(f'[Wallet] _ensure_role_profile wallet warning: {e}')


def generate_jwt_token(user_id, email, app_type='poster'):
    """Generate JWT authentication token scoped to app_type ('poster' | 'partner')."""
    normalized_app = 'partner' if str(app_type).lower() == 'partner' else 'poster'
    payload = {
        'user_id': user_id,
        'email': email,
        'app_type': normalized_app,
        'exp': datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=config.JWT_EXPIRATION_HOURS),
        'iat': datetime.datetime.now(datetime.timezone.utc)
    }
    return jwt.encode(payload, config.SECRET_KEY, algorithm='HS256')


def verify_jwt_token(token):
    """Verify JWT token and return payload"""
    try:
        payload = jwt.decode(token, config.SECRET_KEY, algorithms=['HS256'])
        return payload
    except jwt.ExpiredSignatureError:
        return None
    except jwt.InvalidTokenError:
        return None


MINIMUM_LEGAL_AGE = 18
TERMS_VERSION = '2026-11-12'
MIN_AGE_ERROR_MESSAGE = 'You must be at least 18 years old (legal adult age in India) to use Workmate4u.'
_IST_TZ = datetime.timezone(datetime.timedelta(hours=5, minutes=30))


def _parse_dob_date(dob_value):
    """Parse YYYY-MM-DD (or ISO datetime string) into a datetime.date, or return None."""
    if not dob_value or not isinstance(dob_value, str):
        return None
    raw = dob_value.strip()
    if not raw:
        return None
    date_part = raw.split('T')[0].strip()
    try:
        parsed = datetime.date.fromisoformat(date_part)
    except ValueError:
        return None
    if parsed.year < 1900:
        return None
    return parsed


def calculate_age_years(dob_date, reference_date=None):
    """Exact calendar-year age calculation (handles leap years accurately)."""
    if dob_date is None:
        return None
    today = reference_date or datetime.datetime.now(_IST_TZ).date()
    age = today.year - dob_date.year
    if (today.month, today.day) < (dob_date.month, dob_date.day):
        age -= 1
    return age


def validate_adult_dob(dob_value):
    """Validate that dob_value represents an adult aged >= 18.
    Returns (is_valid: bool, normalized_dob: str | None, error_message: str | None).
    """
    parsed = _parse_dob_date(dob_value)
    if parsed is None:
        return False, None, 'Invalid date of birth format (YYYY-MM-DD required)'
    today = datetime.datetime.now(_IST_TZ).date()
    if parsed > today:
        return False, None, 'Date of birth cannot be in the future'
    age = calculate_age_years(parsed, today)
    if age is None or age < MINIMUM_LEGAL_AGE:
        return False, None, MIN_AGE_ERROR_MESSAGE
    return True, parsed.isoformat(), None


def is_confirmed_underage_user(user_row):
    """True when a user record has a valid stored DOB showing age < 18."""
    if not user_row:
        return False
    parsed = _parse_dob_date(user_row.get('dob'))
    if parsed is None:
        return False
    age = calculate_age_years(parsed)
    return age is not None and age < MINIMUM_LEGAL_AGE


def validate_email(email):
    """Validate email format"""
    pattern = r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$'
    return re.match(pattern, email) is not None


def validate_password(password):
    """Validate password strength"""
    if len(password) < 6:
        return False, "Password must be at least 6 characters"
    if not re.search(r'[A-Za-z]', password):
        return False, "Password must contain at least one letter"
    if not re.search(r'[0-9]', password):
        return False, "Password must contain at least one number"
    return True, "Valid"


def screen_task_content(title, description, category):
    """Screen task content for spam/fraud/abuse patterns.
    Returns (allowed: bool, reason: str). When allowed is False, the task must be rejected.
    Patterns target: bulk account creation, OTP/SMS-for-hire, click farms, money mule,
    selling personal documents/KYC, crypto pump scams, fake reviews, and explicitly illegal work.
    """
    import re as _re
    text = ' '.join([str(title or ''), str(description or '')]).lower()
    text = _re.sub(r'\[grocery_items\].*?\[/grocery_items\]', ' ', text, flags=_re.DOTALL)
    if not text.strip():
        return True, ''

    # Each entry: (compiled_regex, reason). Order matters — first hit wins.
    patterns = [
        # Bulk email / account creation (the example case)
        (r'\b(create|make|open|register|sign[- ]?up|generate|bulk)\b[^.]{0,40}\b(email|emails|gmail|yahoo|outlook|hotmail|account|accounts|id|ids|profile|profiles)\b',
         'Bulk account or email creation tasks are not allowed (anti-spam policy).'),
        (r'\b(per|each|/)\s*(email|account|id|signup|sign[- ]?up|profile)\b',
         'Tasks paying per account/email creation are not allowed.'),

        # Selling / buying accounts or credentials
        (r'\b(sell|buy|rent|hire)\b[^.]{0,30}\b(account|accounts|gmail|whatsapp|instagram|facebook|telegram|otp|sim|number)\b',
         'Buying or selling accounts/credentials is prohibited.'),

        # OTP / SMS verification work
        (r'\b(receive|share|forward|read|provide|give|sell)\b[^.]{0,30}\b(otp|otps|one[- ]time[- ]password|verification\s*code|sms\s*code)\b',
         'OTP/verification-code sharing tasks are prohibited.'),
        (r'\botp\s*(work|task|job|earn)\b', 'OTP-based earning tasks are prohibited.'),

        # KYC / Aadhaar / PAN abuse
        (r'\b(use|share|rent|sell)\b[^.]{0,30}\b(aadhaar|aadhar|pan\s*card|kyc|bank\s*account|upi\s*id)\b',
         'Sharing or renting personal KYC documents is prohibited.'),

        # Click farm / fake engagement
        (r'\b(fake|paid|bulk)\b[^.]{0,20}\b(reviews?|ratings?|likes?|followers?|subscribers?|comments?|votes?)\b',
         'Fake review / engagement / follower tasks are prohibited.'),
        (r'\b(click|watch)\s*(ads|advertisements|videos)\s*(bot|farm|loop)\b',
         'Click-fraud tasks are prohibited.'),

        # Crypto / investment / money mule
        (r'\b(usdt|btc|bitcoin|crypto|forex)\b[^.]{0,30}\b(investment|trade|trading|deposit|recharge|profit|earn)\b',
         'Crypto/forex investment tasks are not permitted on Workmate4u.'),
        (r'\b(money\s*mule|transfer\s*money|launder|cash[- ]out)\b',
         'Money transfer / mule activity is strictly prohibited.'),

        # Hacking / illegal access
        (r'\b(hack|crack|bypass|unlock)\b[^.]{0,30}\b(password|account|server|whatsapp|instagram|facebook|gmail|wifi|otp)\b',
         'Hacking or unauthorized access tasks are prohibited.'),

        # Adult / illicit
        (r'\b(escort|webcam\s*model|adult\s*content|nude|sex\s*chat|drugs?|weed|cocaine|heroin)\b',
         'Adult/illicit-content tasks are not allowed.'),

        # Generic spam keywords
        (r'\b(captcha\s*solving|typing\s*captcha)\b', 'Captcha-solving/spam tasks are not allowed.'),
        (r'\b(spam|spamming)\b[^.]{0,20}\b(email|sms|whatsapp|message)\b',
         'Spam/bulk messaging tasks are not allowed.'),
    ]

    for rx, reason in patterns:
        try:
            if _re.search(rx, text, _re.IGNORECASE):
                return False, reason
        except _re.error:
            continue

    # Heuristic: very low pay-per-unit phrasing ("₹10 per ...") is a strong fraud signal
    if _re.search(r'(₹|rs\.?|inr)\s*\d{1,3}\s*(per|each|/)\s*(email|account|signup|sign[- ]?up|otp|click|like|follower|review)', text):
        return False, 'Per-unit micro-payments for accounts/OTPs/clicks/reviews are not allowed.'

    # Additional hard-block scam categories
    extra_blocks = [
        # Advance-fee / fake-job scams
        (r'\b(registration|joining|training|security|refundable)\s*(fee|deposit|amount|charge)\b',
         'Charging registration/security/joining fees from helpers is prohibited.'),
        (r'\b(pay|deposit|send|transfer)\b[^.]{0,30}\b(first|upfront|in\s*advance|before\s*start)\b',
         'Tasks requiring upfront payment from the helper are not allowed.'),

        # Money / value transfer scams
        (r'\b(gift\s*card|itunes\s*card|amazon\s*voucher|paytm\s*voucher|google\s*play\s*card)\b',
         'Gift-card / voucher purchase tasks are not allowed (common scam vector).'),
        (r'\b(western\s*union|moneygram|wire\s*transfer)\b',
         'Wire-transfer / money-remittance tasks are not allowed.'),
        (r'\b(double|2x|triple)\s*your\s*(money|investment|amount)\b',
         'Investment doubling / get-rich-quick tasks are prohibited.'),
        (r'\b(guaranteed)\s*(returns?|profit|income|earning)\b',
         'Guaranteed-return investment tasks are prohibited.'),
        (r'\b(mlm|multi[- ]level|pyramid|ponzi|chain\s*scheme|matrix\s*scheme)\b',
         'MLM / pyramid / chain schemes are prohibited.'),
        (r'\b(recharge|deposit)\b[^.]{0,20}\b(usdt|btc|trx|binance|crypto)\b',
         'Crypto recharge / deposit tasks are prohibited.'),

        # Account / OTP / KYC theft (additional patterns)
        (r'\bshare\s*(your\s*)?(otp|cvv|pin|password|net[- ]?banking|atm\s*pin)\b',
         'Sharing of OTP/PIN/CVV/banking credentials is strictly prohibited.'),
        (r'\b(give|tell|send)\s*(me\s*)?(your\s*)?(aadhaar|pan|bank|otp|cvv|pin)\b[^.]{0,20}(number|details|copy|photo)?',
         'Asking helpers for Aadhaar/PAN/bank/OTP details is prohibited.'),

        # Fake documents / fraudulent services
        (r'\b(fake|duplicate|forged?)\s*(aadhaar|pan|certificate|degree|marksheet|id|licence|license|passport)\b',
         'Fake/forged document tasks are illegal and prohibited.'),
        (r'\b(buy|sell)\s*(fake|stolen)\b',
         'Sale of fake/stolen goods is prohibited.'),

        # Misleading "earn from home" / no-work scams
        (r'\bearn\s*(₹|rs\.?|inr)?\s*\d{3,}\s*(per\s*)?(day|hour|hr)\b[^.]{0,40}\b(home|mobile|copy[- ]paste|just\s*refer|no\s*work)\b',
         'Misleading earn-from-home / no-work tasks are not allowed.'),
        (r'\b(get\s*rich\s*quick|easy\s*money|no\s*work\s*required)\b',
         'Misleading earnings claims are not allowed.'),

        # Platform-bypass / cash-only outside the app
        (r'\b(pay|paid|payment)\b[^.]{0,15}\b(outside|off)\b[^.]{0,15}\b(app|platform|workmate)\b',
         'Tasks asking to pay outside the platform are not allowed.'),
        (r'\b(skip|bypass|avoid)\b[^.]{0,15}\b(commission|platform|service\s*charge)\b',
         'Bypassing platform commission is not allowed.'),
        (r'\bcash\s*only\b[^.]{0,30}\b(outside|hand|direct)\b',
         'Cash-only / off-platform payment tasks are not allowed.'),

        # Weapons / drugs / illegal services (extra)
        (r'\b(gun|pistol|firearm|ammunition|knife\s*for\s*sale|country\s*made)\b',
         'Weapons-related tasks are prohibited.'),
        (r'\b(mdma|lsd|ganja|hashish|opium|brown\s*sugar)\b',
         'Drug-related tasks are prohibited.'),

        # Child / minor labour prohibition (18+ only platform)
        (r'\b(child\s*labou?r|under\s*18|underage\s*(helper|worker|boy|girl|teen)|minor\s*(worker|helper|boy|girl|for\s*work))\b',
         'Tasks involving minors under 18 years old are strictly prohibited.'),
    ]
    for rx, reason in extra_blocks:
        try:
            if _re.search(rx, text, _re.IGNORECASE):
                return False, reason
        except _re.error:
            continue

    # Phone / email in title or description → forces in-app contact (anti-bypass)
    scan_text = _re.sub(r'https?://\S+', ' ', text)
    if _re.search(r'(?<!\d)(?:\+?91[\s\-]?)?[6-9]\d{9}(?!\d)', scan_text):
        return False, 'Sharing phone numbers in the task is not allowed. Helpers can contact you through in-app chat.'
    if _re.search(r'\b[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}\b', scan_text):
        return False, 'Sharing email addresses in the task is not allowed. Use in-app chat instead.'
    # Whatsapp/telegram links
    if _re.search(r'\b(?:wa\.me|t\.me|telegram\.me|chat\.whatsapp\.com)\b', text):
        return False, 'External chat links (WhatsApp/Telegram) are not allowed in tasks.'

    return True, ''


def flag_task_content(title, description):
    """Soft-flag suspicious-but-ambiguous tasks for admin review.
    Returns (flagged: bool, reason: str). Task is still posted; admin sees it in fraud alerts.
    """
    import re as _re
    text = ' '.join([str(title or ''), str(description or '')]).lower()
    if not text.strip():
        return False, ''

    soft_patterns = [
        (r'\b(deposit|advance|token\s*amount)\b', 'Mentions deposit/advance — review for advance-fee scam.'),
        (r'\b(refer|referral)\b[^.]{0,20}\b(earn|bonus|reward)\b', 'Referral-earning language — possible MLM.'),
        (r'\b(work\s*from\s*home|wfh)\b[^.]{0,30}\b(earn|income|salary|₹|rs)\b', 'Generic WFH earnings claim — review.'),
        (r'\b(easy|simple)\s*(work|task|job)\b[^.]{0,20}\b(high|good)\s*(pay|earnings?)\b', 'Vague high-pay easy-work claim.'),
        (r'\b(urgent|immediate)\s*(payment|cash|money)\b', 'Urgent-payment language — review for pressure tactics.'),
        (r'\b(survey|surveys)\b[^.]{0,20}\b(earn|pay|reward)\b', 'Paid-survey task — verify legitimacy.'),
        (r'\b(data\s*entry)\b[^.]{0,30}\b(₹|rs\.?|inr)?\s*\d{3,}', 'High-pay data-entry — common scam template.'),
    ]
    for rx, reason in soft_patterns:
        try:
            if _re.search(rx, text, _re.IGNORECASE):
                return True, reason
        except _re.error:
            continue
    return False, ''


def get_poster_platform_fee(category):
    """Flat poster platform fee: ₹8 for Grocery & Shopping, ₹12 otherwise."""
    cat = str(category or '').strip().lower().replace('-', '_').replace(' ', '_')
    if cat in ('grocery', 'groceries', 'shopping'):
        return 8.0
    return 12.0


def get_service_charge(category):
    """Return service charge for the given category.
    Service charge ONLY applies to Delivery/Pick&Drop categories (delivery, pickup, transport, moving).
    All other categories return 0.
    Commission rates: 12% helper platform fee and flat ₹12 poster platform fee (incl. GST) across all categories."""
    # Only Delivery/Pick&Drop categories carry a service charge
    DELIVERY_CATEGORIES = {'delivery', 'pickup', 'transport', 'moving'}
    if category not in DELIVERY_CATEGORIES:
        return 0
    # Flat fallback on backend (frontend uses distance-aware calculation)
    delivery_charges = {
        'delivery': 15,
        'pickup':   15,
        'transport': 15,
        'moving':   40,
    }
    return 0  # Extra service charge removed (distance fare is in task budget)


CATEGORY_MIN_PRICES = {
    # Engineering & Skilled Trades
    'electrician': 120.0,
    'plumbing': 120.0,
    'carpentry': 149.0,
    'tech_support': 250.0,
    'tech-support': 250.0,
    'painting': 120.0,
    'vehicle': 179.0,

    # Home & Household
    'laundry': 100.0,
    'household': 150.0,
    'cooking': 79.0,
    'gardening': 250.0,
    'cleaning': 300.0,

    # Shopping, Errands & On-Demand
    'groceries': 50.0,
    'grocery': 50.0,
    'shopping': 50.0,
    'errands': 200.0,
    'errand': 200.0,
    'queue_standing': 200.0,
    'queue-standing': 200.0,
    'event_help': 400.0,
    'event-help': 400.0,
    'eventhelp': 400.0,
    'catering': 500.0,

    # Professional, Creative & Digital
    'data_entry': 150.0,
    'data-entry': 150.0,
    'beauty': 250.0,
    'freelancer': 300.0,
    'freelance': 300.0,
    'techsupport': 250.0,
    'business_admin': 300.0,
    'business-admin': 300.0,
    'graphic_design': 350.0,
    'graphic-design': 350.0,
    'video_audio_editing': 400.0,
    'video-audio-editing': 400.0,
    'digital_marketing': 500.0,
    'digital-marketing': 500.0,
    'web_app_tech': 800.0,
    'web-app-tech': 800.0,
    'photography': 1500.0,

    # Care & Lifestyle
    'pet_care': 150.0,
    'petcare': 150.0,
    'child_care': 200.0,
    'childcare': 200.0,
    'babysitting': 200.0,
    'elder_care': 500.0,
    'eldercare': 500.0,
    'fitness': 250.0,
    'tailoring': 150.0,
    'waste': 100.0,

    # Delivery & Moving (dynamic distance pricing; removed ₹100 static floor for delivery)
    'delivery': 24.0,
    'pickup': 30.0,
    'transport': 50.0,
    'moving': 400.0,

    'other': 100.0,
}


REPAIR_FIXED_PRICES = {
    'electrician': 120.0,
    'plumbing': 120.0,
    'painting': 120.0,
    'carpentry': 149.0,
    'vehicle': 179.0,
}


_LEGACY_REPAIR_PRICES = {
    'electrician': {199.0, 150.0},
    'plumbing': {199.0, 150.0},
    'painting': {199.0, 150.0},
    'carpentry': {249.0, 200.0},
    'vehicle': {299.0, 200.0},
}


def normalize_repair_visit_price(category, price):
    """Map legacy active repair fixed visit prices to current market rates."""
    try:
        cat_lower = str(category or '').lower().strip()
        p = float(price)
        if cat_lower in REPAIR_FIXED_PRICES:
            legacy_vals = _LEGACY_REPAIR_PRICES.get(cat_lower, set())
            if any(abs(p - old) < 0.01 for old in legacy_vals):
                return REPAIR_FIXED_PRICES[cat_lower]
        return p
    except (ValueError, TypeError):
        return price


def get_min_price_for_category(category):
    if not category:
        return 100.0
    cat_lower = str(category).lower()
    if cat_lower == 'delivery':
        return 24.0  # Bike delivery base minimum (₹12/km, min ₹24)
    if cat_lower == 'pickup': return 30.0
    if cat_lower == 'transport': return 50.0
    # Delivery/transport min handled above
    if cat_lower == 'moving':
        return 400.0
    if cat_lower in REPAIR_FIXED_PRICES:
        return REPAIR_FIXED_PRICES[cat_lower]
    return CATEGORY_MIN_PRICES.get(cat_lower, 100.0)


def get_user_by_email(email, app_type=None):
    """Get user by email, preferring active Partner rows when app_type=='partner'."""
    clean_email = str(email or '').strip().lower()
    if not clean_email:
        return None
    with get_db() as (cursor, conn):
        if str(app_type or '').lower() == 'partner':
            cursor.execute(
                f"""SELECT u.* FROM users u
                    LEFT JOIN partner_stores ps ON CAST(ps.owner_partner_id AS VARCHAR) = CAST(u.id AS VARCHAR)
                    WHERE LOWER(TRIM(COALESCE(u.email, ''))) = {PH}
                    ORDER BY
                        CASE LOWER(COALESCE(u.partner_onboarding_status, 'none'))
                            WHEN 'verified' THEN 0
                            WHEN 'approved' THEN 0
                            WHEN 'pending' THEN 1
                            WHEN 'rejected' THEN 2
                            ELSE 3
                        END,
                        CASE WHEN ps.id IS NOT NULL THEN 0 ELSE 1 END,
                        CASE WHEN COALESCE(u.partner_category, '') != '' THEN 0 ELSE 1 END,
                        u.id DESC
                    LIMIT 1""",
                (clean_email,),
            )
        else:
            cursor.execute(f"SELECT * FROM users WHERE LOWER(TRIM(COALESCE(email, ''))) = {PH} LIMIT 1", (clean_email,))
        row = cursor.fetchone()
        return dict_from_row(row)


def get_user_by_id(user_id):
    """Get user by ID"""
    with get_db() as (cursor, conn):
        cursor.execute(f'SELECT * FROM users WHERE id = {PH}', (user_id,))
        row = cursor.fetchone()
        return dict_from_row(row)


def _normalize_partner_onboarding_status(user, app_type='poster'):
    """Normalize heterogeneous onboarding status strings and self-heal approved Partner accounts."""
    raw = str(user.get('partner_onboarding_status') or 'none').strip().lower()
    pcat = str(user.get('partner_category') or '').strip().lower()
    if raw in ('approved', 'verified'):
        return 'verified'
    if raw == 'rejected':
        return 'rejected'

    # Check category-specific verification truth (in case an admin queue verified only the category record)
    if app_type == 'partner' or pcat:
        veh_st = str(user.get('vehicle_verification_status') or '').strip().lower()
        phy_st = str(user.get('physical_verification_status') or '').strip().lower()
        resolved = None
        if pcat == 'delivery' and veh_st in ('verified', 'approved'):
            resolved = 'verified'
        elif pcat in ('home', 'repair') and phy_st in ('verified', 'approved'):
            resolved = 'verified'
        elif pcat in ('store', '', 'vegetable_shop', 'vegetables', 'dairy', 'milk', 'clothing', 'grocery'):
            try:
                with get_db() as (cursor, conn):
                    cursor.execute(
                        f"SELECT is_verified, reject_reason, category FROM partner_stores WHERE CAST(owner_partner_id AS VARCHAR) = {PH} ORDER BY id DESC LIMIT 1",
                        (str(user['id']),),
                    )
                    st = cursor.fetchone()
                    if st:
                        st_d = dict_from_row(st)
                        if st_d.get('is_verified'):
                            resolved = 'verified'
                        elif (st_d.get('reject_reason') or '').strip():
                            resolved = 'rejected'
                        elif raw in ('none', '') and str(user.get('kyc_status') or 'none').strip().lower() in ('pending', 'verified', 'approved'):
                            resolved = 'pending'
                        if pcat != 'store':
                            st_cat = str(st_d.get('category') or '').strip().lower()
                            try:
                                cursor.execute(
                                    f"UPDATE users SET partner_category = 'store', partner_subcategory = COALESCE(NULLIF(partner_subcategory, ''), {PH}) WHERE id = {PH}",
                                    (st_cat or None, user['id']),
                                )
                                conn.commit()
                                user['partner_category'] = 'store'
                                if not user.get('partner_subcategory') and st_cat:
                                    user['partner_subcategory'] = st_cat
                            except Exception:
                                pass
            except Exception:
                pass
        if resolved == 'verified':
            try:
                with get_db() as (cursor, conn):
                    cursor.execute(
                        f"UPDATE users SET partner_onboarding_status = 'verified' WHERE id = {PH} AND LOWER(COALESCE(partner_onboarding_status, 'none')) != 'verified'",
                        (user['id'],),
                    )
                    conn.commit()
            except Exception:
                pass
            return 'verified'
        if resolved:
            return resolved

    if raw in (
        'pending', 'new request', 'submitted', 'submitted by partner',
        'awaiting assignment', 'assigned', 'appointment scheduled',
        'visit started', 'physical verification in progress',
        'verification submitted', 'awaiting team leader review',
        'correction required', 'reverification required',
        'team review completed', 'awaiting admin decision',
        'under review', 'under_review', 'in_progress', 'scheduled',
        'final_review', 'action_required', 'on hold',
    ):
        return 'pending'
    return raw or 'none'


def _find_partner_accounts_for_user(user_row):
    """Return all active/onboarded Partner category accounts belonging to this user's email."""
    if not user_row:
        return []
    email = str(user_row.get('email') or '').strip().lower()
    if not email or '@' not in email:
        return []

    accounts = []
    try:
        with get_db() as (cursor, _):
            cursor.execute(
                f"""SELECT u.id, u.name, u.email, u.phone, u.partner_category, u.partner_subcategory,
                           u.partner_onboarding_status, u.kyc_status,
                           u.vehicle_verification_status, u.physical_verification_status,
                           ps.store_name
                    FROM users u
                    LEFT JOIN partner_stores ps ON CAST(ps.owner_partner_id AS VARCHAR) = CAST(u.id AS VARCHAR)
                    WHERE COALESCE(u.is_banned, FALSE) = FALSE
                      AND (
                          LOWER(COALESCE(u.partner_category, '')) IN ('delivery', 'home', 'repair', 'store', 'freelancer', 'vegetable_shop', 'vegetables', 'dairy', 'milk', 'clothing', 'grocery')
                          OR ps.id IS NOT NULL
                      )
                      AND LOWER(TRIM(COALESCE(u.email, ''))) = {PH}""",
                (email,),
            )
            seen = set()
            cat_order = {'delivery': 0, 'home': 1, 'repair': 2, 'store': 3, 'freelancer': 4}
            for raw in (cursor.fetchall() or []):
                r = dict_from_row(raw)
                rid = str(r['id'])
                if rid in seen:
                    continue
                norm_st = _normalize_partner_onboarding_status(r, app_type='partner')
                if norm_st not in ('verified', 'pending', 'rejected'):
                    continue
                seen.add(rid)
                pcat = str(r.get('partner_category') or '').lower()
                accounts.append({
                    'id': rid,
                    'name': r.get('name') or 'Partner',
                    'email': r.get('email') or '',
                    'partnerCategory': pcat,
                    'partnerSubcategory': r.get('partner_subcategory') or '',
                    'storeName': r.get('store_name') or '',
                    'onboardingStatus': norm_st,
                })
            accounts.sort(key=lambda a: (cat_order.get(a['partnerCategory'], 9), 0 if a['onboardingStatus'] == 'verified' else 1))
    except Exception as _pa_err:
        print(f'[PARTNER ACCOUNTS LOOKUP] note: {_pa_err}')
    return accounts


def user_to_response(user, app_type=None):
    """Convert user dict to safe response (no password), scoped to app_type."""
    if not user:
        return None
    _ensure_bio_skills_columns()
    _ensure_gender_column()
    import json as _json_u
    if not app_type:
        try:
            app_type = getattr(request, 'app_type', None) or _extract_app_type()
        except RuntimeError:
            app_type = 'poster'
    app_type = 'partner' if str(app_type).lower() == 'partner' else 'poster'
    wallet_role = 'partner' if app_type == 'partner' else 'poster'

    _skills_raw = user.get('skills')
    if isinstance(_skills_raw, list):
        _skills = _skills_raw
    elif isinstance(_skills_raw, str) and _skills_raw.strip():
        try:
            _skills = _json_u.loads(_skills_raw)
        except Exception:
            _skills = []
    else:
        _skills = []
    
    # Get role-scoped wallet balance
    wallet = get_or_create_wallet(user['id'], wallet_role=wallet_role)
    wallet_balance = float(wallet.get('balance', 0))
    store_wallet_balance = 0.0
    if app_type == 'partner':
        try:
            sw = get_or_create_wallet(user['id'], wallet_role='store')
            store_wallet_balance = float(sw.get('balance', 0))
        except Exception:
            store_wallet_balance = 0.0
    wallet_low = wallet_balance < 100
    debt_suspended = wallet_balance < 0
    
    # Check admin suspension (is_suspended=True without suspended_until)
    is_suspended = bool(user.get('is_suspended', False))
    admin_suspended = False
    suspension_reason = user.get('suspension_reason', '')
    is_banned = bool(user.get('is_banned', False))
    
    if is_suspended and not user.get('suspended_until'):
        admin_suspended = True  # Permanent admin suspension
    
    # Check timer suspension (auto-clear if expired)
    suspended_until = user.get('suspended_until')
    timer_suspended = False
    suspended_until_iso = None
    if suspended_until:
        if isinstance(suspended_until, str):
            try:
                suspended_until_dt = datetime.datetime.fromisoformat(suspended_until.replace('Z', '+00:00'))
            except:
                suspended_until_dt = None
        else:
            suspended_until_dt = suspended_until
        
        if suspended_until_dt:
            now = datetime.datetime.now(datetime.timezone.utc)
            if suspended_until_dt.tzinfo is None:
                suspended_until_dt = suspended_until_dt.replace(tzinfo=datetime.timezone.utc)
            if now < suspended_until_dt:
                timer_suspended = True
                suspended_until_iso = suspended_until_dt.isoformat()
            else:
                # Auto-clear expired timer suspension
                try:
                    with get_db() as (cursor, conn):
                        cursor.execute(f'UPDATE users SET suspended_until = NULL, is_suspended = FALSE, suspension_reason = NULL WHERE id = {PH}', (user['id'],))
                except:
                    pass
    
    # Daily release count
    daily_release_count = int(user.get('daily_releases', 0) or 0)
    daily_release_date = user.get('daily_release_date', '')
    today = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%d')
    if daily_release_date != today:
        daily_release_count = 0
    
    return {
        'id': user['id'],
        'name': user['name'],
        'email': user['email'],
        'phone': user.get('phone'),
        'dob': user.get('dob'),
        'termsAcceptedAt': user.get('terms_accepted_at').isoformat() if hasattr(user.get('terms_accepted_at'), 'isoformat') else user.get('terms_accepted_at'),
        'profilePhoto': user.get('profile_photo'),
        'avatar': user.get('profile_photo'),
        'bio': user.get('bio'),
        'skills': _skills,
        'rating': float(user.get('rating') or 0),
        'ratingCount': 0,
        'tasksPosted': user.get('tasks_posted', 0),
        'tasksCompleted': user.get('tasks_completed', 0),
        'totalEarnings': float(user.get('total_earnings', 0)),
        'joinedAt': user.get('joined_at'),
        'lastLogin': user.get('last_login'),
        'wallet': wallet_balance,
        'walletLow': wallet_low,
        'walletWarning': 'Please top up your wallet (below ₹100)' if wallet_low else None,
        'debtSuspended': debt_suspended,
        'debtAmount': abs(wallet_balance) if wallet_balance < 0 else 0,
        'timerSuspended': timer_suspended,
        'suspendedUntil': suspended_until_iso,
        'adminSuspended': admin_suspended,
        'suspensionReason': suspension_reason or None,
        'isBanned': is_banned,
        'dailyReleaseCount': daily_release_count,
        'emailVerified': bool(user.get('email_verified', False)),
        'authProvider': user.get('auth_provider', 'email'),
        'kycStatus': user.get('kyc_status', 'none'),
        'kycDocumentType': user.get('kyc_document_type'),
        'kycFlagReason': user.get('kyc_flag_reason'),
        'kycRejectedAt': user.get('kyc_rejected_at').isoformat() if hasattr(user.get('kyc_rejected_at'), 'isoformat') else (str(user.get('kyc_rejected_at')) if user.get('kyc_rejected_at') else None),
        'phoneVerified': bool(user.get('phone_verified', False)),
        'gender': user.get('gender'),
        'physicalVerificationStatus': user.get('physical_verification_status', 'none'),
        'physicalVerificationRejectReason': user.get('physical_verification_reject_reason'),
        'physicalVerificationRejectedAt': user.get('physical_verification_rejected_at').isoformat() if hasattr(user.get('physical_verification_rejected_at'), 'isoformat') else (str(user.get('physical_verification_rejected_at')) if user.get('physical_verification_rejected_at') else None),
        'vehicleVerificationStatus': user.get('vehicle_verification_status', 'none'),
        'vehicleVerificationRejectReason': user.get('vehicle_verification_reject_reason'),
        'vehicleVerificationRejectedAt': user.get('vehicle_verification_rejected_at').isoformat() if hasattr(user.get('vehicle_verification_rejected_at'), 'isoformat') else (str(user.get('vehicle_verification_rejected_at')) if user.get('vehicle_verification_rejected_at') else None),
        'partnerCategory': user.get('partner_category'),
        'partnerSubcategory': user.get('partner_subcategory'),
        'partnerOnboardingStatus': _normalize_partner_onboarding_status(user, app_type=app_type),
        'partnerOnboardingNotes': user.get('partner_onboarding_notes'),
        'partnerOnboardingSubmittedAt': user.get('partner_onboarding_submitted_at').isoformat() if hasattr(user.get('partner_onboarding_submitted_at'), 'isoformat') else (str(user.get('partner_onboarding_submitted_at')) if user.get('partner_onboarding_submitted_at') else None),
        'partnerAddress': user.get('partner_address'),
        'partnerPincode': user.get('partner_pincode'),
        'locationTrackingConsent': bool(user.get('location_tracking_consent', False)),
        'appType': app_type,
        'profileMode': app_type,
        'storeWallet': store_wallet_balance,
    }


# ========================================
# AUTH MIDDLEWARE
# ========================================

def _ensure_partner_session_col():
    """Ensure separate partner_session_token column exists so Poster and Partner logins never clobber each other."""
    try:
        with get_db() as (cursor, conn):
            cursor.execute("ALTER TABLE users ADD COLUMN IF NOT EXISTS partner_session_token VARCHAR(128)")
            conn.commit()
    except Exception:
        pass


def _session_col_for_app(app_type: str) -> str:
    return 'partner_session_token' if str(app_type or '').lower() == 'partner' else 'session_token'


def require_auth(f):
    """Decorator to require authentication"""
    from functools import wraps
    @wraps(f)
    def decorated(*args, **kwargs):
        auth_header = request.headers.get('Authorization', '')
        
        token = auth_header.replace('Bearer ', '')
        if not token:
            return jsonify({'success': False, 'message': 'Authentication required'}), 401
        
        payload = verify_jwt_token(token)
        if not payload:
            return jsonify({'success': False, 'message': 'Invalid or expired token'}), 401
        
        user_id = payload['user_id']
        user_email = payload.get('email', '')
        app_type = 'partner' if str(payload.get('app_type', 'poster')).lower() == 'partner' else 'poster'
        sess_col = _session_col_for_app(app_type)
        # Verify user exists in DB and this specific app session wasn't logged out
        try:
            _ensure_partner_session_col()
            with get_db() as (cursor, conn):
                cursor.execute(f'SELECT id, {sess_col} FROM users WHERE id = {PH}', (user_id,))
                row = cursor.fetchone()
                if not row and user_email:
                    cursor.execute(
                        f'SELECT id, {sess_col} FROM users WHERE LOWER(email) = LOWER({PH})',
                        (user_email,),
                    )
                    row = cursor.fetchone()
                if not row:
                    return jsonify({
                        'success': False,
                        'message': 'Account session expired. Please login again.',
                        'code': 'USER_NOT_FOUND',
                    }), 401
                row_dict = dict_from_row(row)
                user_id = row_dict['id']
                if row_dict.get(sess_col) == 'LOGGED_OUT':
                    return jsonify({'success': False, 'message': 'Session expired. Please login again.'}), 401
        except Exception:
            pass  # If DB check fails, allow request (don't lock out users on DB hiccup)

        request.user_id = user_id
        request.user_email = user_email
        request.app_type = app_type
        return f(*args, **kwargs)
    return decorated


def require_app(expected_app_type):
    """Decorator to enforce that the JWT belongs to the specified app ('poster' or 'partner')."""
    from functools import wraps
    expected = 'partner' if str(expected_app_type).lower() == 'partner' else 'poster'
    def decorator(f):
        @wraps(f)
        def wrapped(*args, **kwargs):
            actual = getattr(request, 'app_type', 'poster')
            if actual != expected:
                app_label = 'Workmate4u Partner' if expected == 'partner' else 'Workmate4u'
                return jsonify({
                    'success': False,
                    'message': f'This action is only available in the {app_label} app.',
                    'wrongApp': True,
                    'expectedAppType': expected,
                }), 403
            return f(*args, **kwargs)
        return wrapped
    return decorator


def require_admin(f):
    """Decorator to require admin privileges (is_admin=True in DB)"""
    from functools import wraps
    @wraps(f)
    def decorated(*args, **kwargs):
        # First ensure the user is authenticated
        auth_header = request.headers.get('Authorization', '')
        token = auth_header.replace('Bearer ', '')
        if not token:
            return jsonify({'success': False, 'message': 'Authentication required'}), 401
        payload = verify_jwt_token(token)
        if not payload:
            return jsonify({'success': False, 'message': 'Invalid or expired token'}), 401
        user_id = payload['user_id']
        request.user_id = user_id
        request.user_email = payload['email']
        # Mark this request as admin context so get_db() uses ADMIN_DATABASE_URL
        from flask import g
        g.use_admin_db = True
        # Check is_admin flag
        try:
            with get_db() as (cursor, conn):
                cursor.execute(f'SELECT is_admin FROM users WHERE id = {PH}', (user_id,))
                row = cursor.fetchone()
                if not row or not dict_from_row(row).get('is_admin'):
                    return jsonify({'success': False, 'message': 'Admin access required'}), 403
        except Exception:
            return jsonify({'success': False, 'message': 'Admin access required'}), 403
        return f(*args, **kwargs)
    return decorated


# ========================================
# SOCKET.IO EVENT HANDLERS - REAL-TIME CHAT
# ========================================

# Track active chat connections & authenticated socket sessions
task_users = {}  # {task_id: {user_id: sid}}
authenticated_sids = {}  # {sid: user_id}


def _resolve_socket_user_id(sid, data=None):
    data = data if isinstance(data, dict) else {}
    token = data.get('token')
    if token:
        payload = verify_jwt_token(token)
        if payload and payload.get('user_id') is not None:
            uid = str(payload['user_id'])
            authenticated_sids[sid] = uid
            socketio.enter_room(sid, f'user_{uid}')
            return uid
    return authenticated_sids.get(sid)


@socketio.event
def connect(sid, environ, auth=None):
    """Client connected to Socket.IO (chat, task offers, or store live alarms)."""
    try:
        auth_dict = auth if isinstance(auth, dict) else {}
        token = auth_dict.get('token')
        task_id = auth_dict.get('taskId')

        if token:
            payload = verify_jwt_token(token)
            if not payload:
                # Allow anonymous upgrade fallback instead of hard-failing socket reconnects
                print(f"⚠️ Socket.IO token expired/invalid for ({sid}); joined as unauthenticated")
                return True

            user_id = str(payload['user_id'])
            authenticated_sids[sid] = user_id
            socketio.enter_room(sid, f'user_{user_id}')

            if task_id:
                task_users.setdefault(task_id, {})[user_id] = sid
                room = f'task_{task_id}'
                socketio.enter_room(sid, room)
                socketio.emit('user_joined', {
                    'userId': user_id,
                    'timestamp': datetime.datetime.now(datetime.timezone.utc).isoformat()
                }, room=room)
                print(f"✅ User {user_id} connected to chat for task {task_id}")
            else:
                print(f"✅ User {user_id} connected to Socket.IO ({sid})")
        else:
            print(f"✅ Anonymous Socket.IO client connected ({sid})")
        return True
    except Exception as e:
        print(f"❌ Connection error: {e}")
        return True


@socketio.event
def join_user(sid, data=None):
    """Authenticate an existing Socket.IO session into user_<id> room."""
    uid = _resolve_socket_user_id(sid, data)
    if uid:
        socketio.emit('notification', {'type': 'user_joined', 'userId': uid}, to=sid)


@socketio.event
def join_task(sid, data=None):
    """Join a task live-tracking / chat room."""
    data = data if isinstance(data, dict) else {}
    task_id = data.get('taskId') or data.get('task_id')
    if not task_id:
        return

    _resolve_socket_user_id(sid, data)
    room = f'task_{task_id}'
    socketio.enter_room(sid, room)

    socketio.emit('notification', {
        'message': 'Connected to task updates',
        'type': 'connected'
    }, to=sid)

@socketio.event
def send_message(sid, data=None):
    """Send a chat message via Socket.IO"""
    data = data if isinstance(data, dict) else {}
    message = str(data.get('message') or '').strip()
    task_id = data.get('taskId')
    token = data.get('token')
    
    if not message:
        return
    
    payload = verify_jwt_token(token)
    if not payload:
        return
    
    user_id = str(payload['user_id'])
    user_name = data.get('userName', 'User')
    
    now_dt = datetime.datetime.now(datetime.timezone.utc)
    timestamp = now_dt.isoformat()
    room = f'task_{task_id}'
    
    recipient_id = None
    notif_title = f'💬 Message from {user_name}'
    notif_body = f'New message from {user_name}'
    msg_id = None

    with get_db() as (cursor, conn):
        _ensure_chat_messages_table()
        cursor.execute(f'SELECT id, title, posted_by, accepted_by FROM tasks WHERE id = {PH}', (task_id,))
        task_row = cursor.fetchone()
        task_dict = dict_from_row(task_row) if task_row else {}

        posted_by = str(task_dict.get('posted_by') or '').strip()
        accepted_by = str(task_dict.get('accepted_by') or '').strip()

        col_set = _get_chat_columns(cursor)

        if user_id == posted_by:
            recipient_id = accepted_by if accepted_by else None
        elif accepted_by and user_id == accepted_by:
            recipient_id = posted_by if posted_by else None

        fields = ['task_id', 'message']
        values = [task_id, message]
        if 'user_id' in col_set:
            fields.append('user_id')
            values.append(user_id)
        if 'sender_id' in col_set:
            fields.append('sender_id')
            values.append(user_id)
        if 'receiver_id' in col_set:
            fields.append('receiver_id')
            values.append(recipient_id if recipient_id else user_id)
        if 'user_name' in col_set:
            fields.append('user_name')
            values.append(user_name)
        if 'timestamp' in col_set:
            fields.append('timestamp')
            values.append(now_dt)
        if 'created_at' in col_set:
            fields.append('created_at')
            values.append(now_dt)

        cols_sql = ', '.join(fields)
        placeholders = ', '.join([PH] * len(fields))

        cursor.execute(f'''
            INSERT INTO chat_messages ({cols_sql})
            VALUES ({placeholders})
            RETURNING id
        ''', tuple(values))
        inserted = cursor.fetchone()
        msg_id = inserted['id'] if inserted and isinstance(inserted, dict) and 'id' in inserted else (inserted[0] if inserted else None)

        if recipient_id:
            task_title = task_dict.get("title") or "Task"
            notif_title = f'💬 Message from {user_name}'
            notif_body = f'{user_name}: New message on "{task_title}"'
            try:
                notif_data = json.dumps({
                    'type': 'chat',
                    'taskId': str(task_id),
                    'task_id': str(task_id),
                    'senderName': user_name,
                    'senderId': user_id
                })
                cursor.execute(f'''
                    INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (recipient_id, task_id, 'chat_message', notif_title, notif_body, 'unread', notif_data, timestamp))
            except Exception as n_err:
                print(f'[Chat Socket] DB notification warning: {n_err}')

    # Broadcast message to task room
    socketio.emit('new_message', {
        'id': msg_id,
        'taskId': task_id,
        'userId': user_id,
        'userName': user_name,
        'message': message,
        'timestamp': timestamp
    }, room=room)

    if recipient_id:
        try:
            fcm_sent = send_fcm_to_user(
                recipient_id,
                notif_title,
                notif_body,
                data={
                    'type': 'chat',
                    'task_id': str(task_id),
                    'taskId': str(task_id),
                    'message_id': str(msg_id or ''),
                    'sender_name': str(user_name),
                    'sender_id': str(user_id),
                },
                channel='workmate4u_chat'
            )
            print(f'[Chat Socket] FCM push to recipient={recipient_id} task={task_id} sent={fcm_sent}')
        except Exception as f_err:
            print(f'[Chat Socket] FCM warning: {f_err}')

        try:
            send_push_to_user(recipient_id, notif_title, notif_body, f'/chat/{task_id}')
        except Exception as p_err:
            print(f'[Chat Socket] Web push warning: {p_err}')
    
    print(f"💬 Message from {user_name}: {message[:50]}...")

@socketio.event
def typing_indicator(sid, data=None):
    """Show when user is typing"""
    data = data if isinstance(data, dict) else {}
    task_id = data.get('taskId')
    token = data.get('token')
    user_name = data.get('userName', 'User')
    
    payload = verify_jwt_token(token)
    if not payload or not task_id:
        return
    
    room = f'task_{task_id}'
    socketio.emit('user_typing', {
        'userName': user_name
    }, room=room, skip_sid=sid)

@socketio.event
def disconnect(sid):
    """User disconnected"""
    authenticated_sids.pop(sid, None)
    for tid, members in list(task_users.items()):
        for uid, tracked_sid in list(members.items()):
            if tracked_sid == sid:
                members.pop(uid, None)
        if not members:
            task_users.pop(tid, None)
    print(f"🔌 Socket.IO client {sid} disconnected")


@socketio.event
def join_store(sid, data=None):
    """Store Partner joins room to receive real-time 120s order alarms."""
    data = data if isinstance(data, dict) else {}
    _resolve_socket_user_id(sid, data)
    store_id = data.get('storeId') or data.get('store_id')
    if store_id:
        socketio.enter_room(sid, f'store_{store_id}')


@socketio.event
def join_support_ticket(sid, data=None):
    """Join a real-time support ticket room for live customer-agent chat."""
    data = data if isinstance(data, dict) else {}
    ticket_ref = str(data.get('ticketId') or data.get('ticket_id') or '').strip()
    token = data.get('token')
    if not ticket_ref or not token:
        return

    payload = verify_jwt_token(token)
    if not payload:
        return

    req_uid = str(payload.get('user_id', ''))
    try:
        with get_db() as (cursor, conn):
            _ensure_support_tables(cursor)
            row = _find_support_ticket_row(cursor, ticket_ref)
            if not row:
                return
            is_owner = str(row.get('user_id') or '') == req_uid
            if not is_owner:
                cursor.execute(f'SELECT is_admin FROM users WHERE id = {PH}', (req_uid,))
                u_row = dict_from_row(cursor.fetchone()) or {}
                if not u_row.get('is_admin'):
                    return
            canonical_id = str(row.get('ticket_number') or row.get('id'))
            socketio.enter_room(sid, f'support_ticket_{canonical_id}')
            socketio.emit('support:joined', {'ticket_id': canonical_id}, to=sid)
    except Exception as e:
        print(f"⚠️ join_support_ticket error: {e}")


@socketio.event
def leave_support_ticket(sid, data=None):
    """Leave a support ticket Socket.IO room."""
    data = data if isinstance(data, dict) else {}
    ticket_ref = str(data.get('ticketId') or data.get('ticket_id') or '').strip()
    if ticket_ref:
        socketio.leave_room(sid, f'support_ticket_{ticket_ref}')


@socketio.event
def join_support_admin_desk(sid, data=None):
    """Join the WorkmateAdmin support desk room for incoming ticket notifications."""
    data = data if isinstance(data, dict) else {}
    ai_token = str(data.get('aiToken') or data.get('ai_token') or '').strip()
    token = data.get('token')
    authorized = False
    if ai_token and ai_token == _AI_TEAM_TOKEN:
        authorized = True
    elif token:
        payload = verify_jwt_token(token)
        if payload:
            try:
                with get_db() as (cursor, conn):
                    cursor.execute(f'SELECT is_admin FROM users WHERE id = {PH}', (str(payload.get('user_id', '')),))
                    u_row = dict_from_row(cursor.fetchone()) or {}
                    authorized = bool(u_row.get('is_admin'))
            except Exception:
                authorized = False
    if authorized:
        socketio.enter_room(sid, 'support_admin_desk')
        socketio.emit('support:admin_joined', {'room': 'support_admin_desk'}, to=sid)


# ========================================
# API ROUTES - AUTHENTICATION
# ========================================

@app.route('/api/auth/register', methods=['POST'])
@rate_limit('5 per minute')
def register():
    """Register a new user"""
    data = request.get_json()
    if not data:
        return jsonify({'success': False, 'message': 'Request body required'}), 400

    try:

        # Validate required fields
        required = ['name', 'email', 'password', 'dob']
        for field in required:
            if not data.get(field):
                return jsonify({'success': False, 'message': f'{field} is required'}), 400

        name = html_escape(data['name'].strip())
        email = data['email'].strip().lower()
        password = data['password']
        phone = data.get('phone', '').strip()
        dob = data['dob']

        # Validate email
        if not validate_email(email):
            return jsonify({'success': False, 'message': 'Invalid email format'}), 400

        # Validate password
        is_valid, message = validate_password(password)
        if not is_valid:
            return jsonify({'success': False, 'message': message}), 400

        # Check if email already exists (activate separate app profile if password matches)
        app_type = _extract_app_type(data)
        existing_user = get_user_by_email(email, app_type=app_type)
        if existing_user and app_type == 'partner':
            ex_onb = (existing_user.get('partner_onboarding_status') or 'none').lower()
            if ex_onb in ('none', 'rejected'):
                try:
                    from partner_marketplace import cleanup_unapproved_partner_account
                    if cleanup_unapproved_partner_account(existing_user['id']):
                        existing_user = None
                except Exception as _ce:
                    print(f'[REGISTER] Cleanup unapproved draft note: {_ce}')
        if existing_user:
            if existing_user.get('auth_provider') == 'google':
                return jsonify({
                    'success': False,
                    'message': 'This email uses Google Sign-In. Please tap Continue with Google to access your separate app profile.'
                }), 400
            if check_password_hash(existing_user['password_hash'], password):
                if app_type != 'partner' or (existing_user.get('partner_onboarding_status') or '').lower() == 'verified':
                    _ensure_role_profile(existing_user['id'], app_type, existing_user.get('name'))
                token = generate_jwt_token(existing_user['id'], email, app_type=app_type)
                refreshed = get_user_by_id(existing_user['id'])
                return jsonify({
                    'success': True,
                    'message': f'Activated your separate {app_type.title()} profile.',
                    'token': token,
                    'appType': app_type,
                    'user': user_to_response(refreshed, app_type=app_type),
                    'requiresVerification': False
                }), 200
            return jsonify({
                'success': False,
                'message': 'This email is already registered on Workmate4u. Please sign in with your existing password to activate your separate app profile.'
            }), 400

        # Validate age (must be 18+ legal adult in India)
        dob_ok, normalized_dob, dob_err = validate_adult_dob(dob)
        if not dob_ok:
            return jsonify({'success': False, 'message': dob_err}), 400
        dob = normalized_dob
        gender_raw = (data.get('gender') or '').strip().lower()
        gender_val = gender_raw if gender_raw in ('male', 'female', 'other') else None

        # Prevent duplicate accounts using the same mobile number on Poster app
        # (Partner app allows same Aadhaar/PAN/phone once per category, validated at category/KYC onboarding)
        if phone and app_type != 'partner':
            with get_db() as (cursor, _):
                ok_dup, dup_msg = _check_identity_duplicates(cursor, None, phone=phone, app_type='poster')
                if not ok_dup:
                    return jsonify({'success': False, 'message': dup_msg}), 409

        # Create user
        user_id = generate_user_id()
        password_hash = generate_password_hash(password, method='pbkdf2:sha256')
        joined_at = datetime.datetime.now(datetime.timezone.utc).isoformat()

        with get_db() as (cursor, conn):
            try:
                _ensure_terms_columns()
                _ensure_gender_column()
                _ensure_partner_session_col()
                sess_col = _session_col_for_app(app_type)
                sess_tok = secrets.token_hex(32)
                terms_at = data.get('terms_accepted_at') or joined_at
                terms_ver = (data.get('terms_version') or TERMS_VERSION).strip() or TERMS_VERSION
                loc_consent = bool(data.get('location_tracking_consent', False))
                cursor.execute(f'''
                    INSERT INTO users (id, name, email, password_hash, phone, dob, gender, {sess_col}, joined_at, terms_accepted_at, terms_version, location_tracking_consent)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (user_id, name, email, password_hash, phone, dob, gender_val, sess_tok, joined_at, terms_at, terms_ver, loc_consent))
                conn.commit()  # Explicitly commit the transaction
            except Exception as e:
                conn.rollback()  # Rollback on error
                print(f"[ERROR] Registration failed: {str(e)}")
                return jsonify({'success': False, 'message': 'Email already registered'}), 400

        # Generate token scoped to app_type (Partner profile/wallet created only on Admin approval)
        if app_type != 'partner':
            _ensure_role_profile(user_id, app_type, name)
        token = generate_jwt_token(user_id, email, app_type=app_type)
        user = get_user_by_id(user_id)

        # Email OTP verification is currently disabled (SendGrid plan paused).
        response = {
            'success': True,
            'message': 'Registration successful.',
            'token': token,
            'appType': app_type,
            'user': user_to_response(user, app_type=app_type),
            'requiresVerification': False
        }
        return jsonify(response), 201

    except Exception as e:
        print(f'[REGISTER] Error: {e}')
        import traceback; traceback.print_exc()
        err = str(e).lower()
        if any(k in err for k in [
            'could not connect', 'connection', 'timeout', 'server closed',
            'operationalerror', 'database', 'relation', 'does not exist',
        ]):
            return jsonify({'success': False, 'message': 'Service is starting up. Please try again in a few seconds.'}), 503
        return jsonify({'success': False, 'message': 'Registration failed. Please try again.'}), 500




@app.route('/api/auth/login', methods=['POST'])
@rate_limit('10 per minute')
def login():
    """Login user"""
    data = request.get_json()
    if not data:
        return jsonify({'success': False, 'message': 'Request body required'}), 400

    email = data.get('email', '').strip().lower()
    password = data.get('password', '')

    if not email or not password:
        return jsonify({'success': False, 'message': 'Email and password required'}), 400

    try:
        app_type = _extract_app_type(data)
        # Get user (preferring existing Partner account when logging in via Partner app)
        user = get_user_by_email(email, app_type=app_type)
        if not user:
            return jsonify({'success': False, 'message': 'Invalid email or password'}), 401

        # If this account is linked to Google sign-in, guide the user clearly.
        if user.get('auth_provider') == 'google':
            return jsonify({
                'success': False,
                'message': 'This account uses Google Sign-In. Please continue with Google.',
                'needsGoogleSignIn': True
            }), 400

        # Verify password
        if not check_password_hash(user['password_hash'], password):
            return jsonify({'success': False, 'message': 'Invalid email or password'}), 401

        # Check if user is banned
        if user.get('is_banned'):
            return jsonify({'success': False, 'message': 'Your account has been permanently banned. Contact support for assistance.'}), 403

        # Reject confirmed underage (<18) accounts
        if is_confirmed_underage_user(user):
            return jsonify({'success': False, 'message': MIN_AGE_ERROR_MESSAGE}), 403

        # Update last login for this app_type (scoped so Poster & Partner don't log each other out)
        app_type = _extract_app_type(data)
        sess_col = _session_col_for_app(app_type)
        _ensure_partner_session_col()
        with get_db() as (cursor, conn):
            last_login = datetime.datetime.now(datetime.timezone.utc).isoformat()
            session_token = secrets.token_hex(32)
            cursor.execute(f'''
                UPDATE users SET last_login = {PH}, {sess_col} = {PH} WHERE id = {PH}
            ''', (last_login, session_token, user['id']))

        # Generate token scoped to app_type & enforce 24h verification timeout
        if app_type == 'partner':
            try:
                from partner_marketplace import enforce_partner_verification_24h_timeout
                enforce_partner_verification_24h_timeout(user['id'])
            except Exception:
                pass
        user = get_user_by_id(user['id'])
        partner_accounts = _find_partner_accounts_for_user(user) if app_type == 'partner' else []
        if (
            app_type == 'partner'
            and len(partner_accounts) == 1
            and str(partner_accounts[0]['id']) != str(user['id'])
            and _normalize_partner_onboarding_status(user, app_type='partner') == 'none'
        ):
            target_pid = partner_accounts[0]['id']
            with get_db() as (cursor, conn):
                cursor.execute(
                    f'UPDATE users SET last_login = {PH}, {sess_col} = {PH} WHERE id = {PH}',
                    (datetime.datetime.now(datetime.timezone.utc).isoformat(), secrets.token_hex(32), target_pid),
                )
                conn.commit()
            user = get_user_by_id(target_pid)
        resp_user = user_to_response(user, app_type=app_type)
        if app_type != 'partner' or resp_user.get('partnerOnboardingStatus') == 'verified':
            _ensure_role_profile(user['id'], app_type, user.get('name'))
        token = generate_jwt_token(user['id'], email, app_type=app_type)

        return jsonify({
            'success': True,
            'message': 'Login successful',
            'token': token,
            'appType': app_type,
            'user': resp_user,
            'hasMultiplePartnerAccounts': len(partner_accounts) > 1,
            'partnerAccounts': partner_accounts,
        })

    except Exception as e:
        print(f'[LOGIN] Error: {e}')
        import traceback; traceback.print_exc()
        err = str(e).lower()
        if any(k in err for k in [
            'could not connect', 'connection', 'timeout', 'server closed',
            'operationalerror', 'database', 'relation', 'does not exist',
        ]):
            return jsonify({'success': False, 'message': 'Login service is starting up. Please try again in a few seconds.'}), 503
        return jsonify({'success': False, 'message': 'Login failed. Please try again.'}), 500


@app.route('/api/auth/partner-select-account', methods=['POST'])
@require_auth
def select_partner_account():
    """Switch login session between Partner category accounts verified for the same identity."""
    data = request.get_json(silent=True) or {}
    target_uid = str(data.get('targetUserId') or data.get('userId') or '').strip()
    if not target_uid:
        return jsonify({'success': False, 'message': 'targetUserId is required'}), 400

    current_user = get_user_by_id(request.user_id)
    if not current_user:
        return jsonify({'success': False, 'message': 'User not found'}), 404

    eligible = _find_partner_accounts_for_user(current_user)
    if not any(str(a['id']) == target_uid for a in eligible):
        return jsonify({'success': False, 'message': 'Selected partner account does not belong to your verified identity.'}), 403

    target_user = get_user_by_id(target_uid)
    if not target_user or target_user.get('is_banned'):
        return jsonify({'success': False, 'message': 'Selected partner account is unavailable.'}), 403

    _ensure_partner_session_col()
    with get_db() as (cursor, conn):
        cursor.execute(
            f"UPDATE users SET last_login = {PH}, partner_session_token = {PH} WHERE id = {PH}",
            (datetime.datetime.now(datetime.timezone.utc).isoformat(), secrets.token_hex(32), target_uid),
        )
        conn.commit()

    resp_user = user_to_response(target_user, app_type='partner')
    if resp_user.get('partnerOnboardingStatus') == 'verified':
        _ensure_role_profile(target_uid, 'partner', target_user.get('name'))
    new_token = generate_jwt_token(target_uid, target_user.get('email', ''), app_type='partner')
    return jsonify({
        'success': True,
        'message': 'Partner account selected',
        'token': new_token,
        'appType': 'partner',
        'user': resp_user,
    })


@app.route('/api/auth/me', methods=['GET'])
@require_auth
def get_current_user():
    """Get current authenticated user with real-time computed stats"""
    if getattr(request, 'app_type', 'poster') == 'partner':
        try:
            from partner_marketplace import enforce_partner_verification_24h_timeout
            enforce_partner_verification_24h_timeout(request.user_id)
        except Exception:
            pass
    user = get_user_by_id(request.user_id)
    if not user:
        return jsonify({'success': False, 'message': 'User not found'}), 404
    
    resp = user_to_response(user, app_type=getattr(request, 'app_type', 'poster'))
    
    # Compute real-time stats from DB to ensure accuracy
    try:
        with get_db() as (cursor, conn):
            # Count completed (paid) tasks as helper
            cursor.execute(f'''
                SELECT COUNT(*) as cnt FROM tasks
                WHERE accepted_by = {PH} AND status = 'paid'
            ''', (request.user_id,))
            row = dict_from_row(cursor.fetchone())
            real_completed = int(row['cnt'] or 0)
            
            # Count posted tasks
            cursor.execute(f'''
                SELECT COUNT(*) as cnt FROM tasks
                WHERE posted_by = {PH}
            ''', (request.user_id,))
            row = dict_from_row(cursor.fetchone())
            real_posted = int(row['cnt'] or 0)
            
            # Sum actual earnings from wallet credit transactions for this user
            cursor.execute(f'''
                SELECT COALESCE(SUM(amount), 0) as total FROM wallet_transactions
                WHERE user_id = {PH} AND type = 'credit' AND description LIKE '%%Task payment received%%'
            ''', (request.user_id,))
            row = dict_from_row(cursor.fetchone())
            credit_total = float(row['total'] or 0)
            
            # Sum deductions (commissions)
            cursor.execute(f'''
                SELECT COALESCE(SUM(ABS(amount)), 0) as total FROM wallet_transactions
                WHERE user_id = {PH} AND type = 'deduction' AND description LIKE '%%Commission%%'
            ''', (request.user_id,))
            row = dict_from_row(cursor.fetchone())
            deduction_total = float(row['total'] or 0)
            
            real_earnings = credit_total - deduction_total
            
            # Compute live rating + count from helper_ratings
            cursor.execute(f'''
                SELECT AVG(rating) as avg_r, COUNT(*) as cnt
                FROM helper_ratings WHERE rated_id = {PH}
            ''', (request.user_id,))
            row = dict_from_row(cursor.fetchone())
            reviews_count = int(row['cnt'] or 0)
            
            # Override with computed values
            resp['tasksCompleted'] = max(real_completed, int(resp.get('tasksCompleted') or 0))
            resp['tasksPosted'] = max(real_posted, int(resp.get('tasksPosted') or 0))
            if real_earnings > 0:
                resp['totalEarnings'] = round(real_earnings, 2)
            resp['reviewsCount'] = reviews_count
            resp['ratingCount'] = reviews_count
            avg_r_val = float(row['avg_r'] or 0)
            if reviews_count > 0:
                resp['rating'] = round(avg_r_val, 2)
            # Compute rank from reviews + rating
            if reviews_count == 0:
                resp['rank'] = 'New'
            elif reviews_count >= 50 and avg_r_val >= 4.8:
                resp['rank'] = 'Elite'
            elif reviews_count >= 25 and avg_r_val >= 4.5:
                resp['rank'] = 'Platinum'
            elif reviews_count >= 10 and avg_r_val >= 4.0:
                resp['rank'] = 'Gold'
            elif reviews_count >= 5 and avg_r_val >= 3.5:
                resp['rank'] = 'Silver'
            else:
                resp['rank'] = 'Bronze'
    except Exception as e:
        print(f'⚠️ Stats computation error: {e}')
    
    fresh_token = generate_jwt_token(
        request.user_id,
        getattr(request, 'user_email', None) or (user.get('email') if isinstance(user, dict) else ''),
        app_type=getattr(request, 'app_type', 'poster'),
    )
    return jsonify({
        'success': True,
        'token': fresh_token,
        'user': resp
    })


@app.route('/api/auth/logout', methods=['POST'])
@require_auth
def logout():
    """Logout user for the active app only (Poster vs Partner) and revoke its push token."""
    data = request.get_json(silent=True) or {}
    active_app = getattr(request, 'app_type', None) or _extract_app_type(data) or 'poster'
    active_app = 'partner' if str(active_app).lower() == 'partner' else 'poster'
    sess_col = _session_col_for_app(active_app)
    _ensure_partner_session_col()
    with get_db() as (cursor, conn):
        if active_app == 'poster':
            cursor.execute(
                f"UPDATE users SET {sess_col} = 'LOGGED_OUT', fcm_token = NULL WHERE id = {PH}",
                (request.user_id,)
            )
        else:
            cursor.execute(
                f"UPDATE users SET {sess_col} = 'LOGGED_OUT' WHERE id = {PH}",
                (request.user_id,)
            )
        try:
            cursor.execute(
                f"DELETE FROM push_subscriptions WHERE CAST(user_id AS VARCHAR) = {PH} AND app_type = {PH}",
                (str(request.user_id), active_app),
            )
        except Exception:
            pass
        conn.commit()
    
    return jsonify({'success': True, 'message': 'Logged out successfully'})


@app.route('/api/auth/send-verification-otp', methods=['POST'])
@require_auth
def send_verification_otp():
    """Email OTP verification is currently disabled (SendGrid plan paused)."""
    return jsonify({
        'success': False,
        'message': 'Email OTP verification is temporarily disabled.',
        'disabled': True,
    }), 410


@app.route('/api/auth/verify-email', methods=['POST'])
@require_auth
def verify_email():
    """Email OTP verification is currently disabled."""
    return jsonify({
        'success': False,
        'message': 'Email OTP verification is temporarily disabled.',
        'disabled': True,
    }), 410


# ========================================
# API ROUTES - MIGRATE LOCAL SUSPENSION
# ========================================

@app.route('/api/user/migrate-suspension', methods=['POST'])
@require_auth
def migrate_local_suspension():
    """Migrate a localStorage-based suspension timer to the server DB.
    Called once per device for accounts suspended before server-side tracking."""
    data = request.get_json() or {}
    suspended_until_ms = data.get('suspendedUntil')  # epoch milliseconds from localStorage
    
    if not suspended_until_ms:
        return jsonify({'success': False, 'message': 'Missing suspendedUntil'}), 400
    
    try:
        suspended_until_ms = int(suspended_until_ms)
        until_dt = datetime.datetime.fromtimestamp(suspended_until_ms / 1000, tz=datetime.timezone.utc)
    except (ValueError, OSError):
        return jsonify({'success': False, 'message': 'Invalid timestamp'}), 400
    
    now = datetime.datetime.now(datetime.timezone.utc)
    if until_dt <= now:
        # Already expired — no need to migrate
        return jsonify({'success': True, 'migrated': False, 'reason': 'expired'})
    
    with get_db() as (cursor, conn):
        # Only migrate if server doesn't already have a suspension
        cursor.execute(f'SELECT suspended_until FROM users WHERE id = {PH}', (request.user_id,))
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'User not found'}), 404
        
        row_dict = dict_from_row(row) if not isinstance(row, dict) else row
        existing = row_dict.get('suspended_until')
        
        if existing:
            # Server already has a suspension — don't overwrite
            return jsonify({'success': True, 'migrated': False, 'reason': 'already_set'})
        
        until_iso = until_dt.isoformat()
        cursor.execute(f'''
            UPDATE users SET suspended_until = {PH}, is_suspended = {PH},
                suspension_reason = {PH}, suspended_at = {PH}
            WHERE id = {PH}
        ''', (until_iso, True, 'Migrated from local device', now.isoformat(), request.user_id))
        print(f"✅ Migrated local suspension for user {request.user_id} until {until_iso}")
    
    return jsonify({'success': True, 'migrated': True, 'suspendedUntil': until_dt.isoformat()})


# ========================================
# API ROUTES - PASSWORD RESET
# ========================================

@app.route('/api/auth/forgot-password', methods=['POST'])
def forgot_password():
    """Password reset OTP is temporarily disabled (SendGrid plan paused)."""
    return jsonify({
        'success': False,
        'message': 'OTP password reset is temporarily unavailable. Please contact Workmate4u support.',
        'disabled': True,
    }), 410


# ============================================================
# Phone OTP verification (separate from email/password reset OTP)
# ============================================================
def _normalize_phone(raw):
    """Strip spaces/dashes, default +91 for 10-digit Indian numbers."""
    if not raw:
        return None
    s = ''.join(ch for ch in str(raw) if ch.isdigit() or ch == '+')
    if not s:
        return None
    if s.startswith('+'):
        return s
    if len(s) == 10:
        return '+91' + s
    if len(s) == 12 and s.startswith('91'):
        return '+' + s
    return s


def _send_sms_otp(phone, otp):
    """Send OTP via Fast2SMS Quick SMS route if FAST2SMS_API_KEY set, else log to console.
    Returns (success, message). Never raises."""
    api_key = os.environ.get('FAST2SMS_API_KEY', '').strip()
    if not api_key:
        # Dev/staging fallback: log only. NOT secure for production.
        print(f"[SMS-OTP-DEV] phone={phone} otp={otp}  (set FAST2SMS_API_KEY to enable real SMS)", flush=True)
        return True, 'logged'
    try:
        import requests
        # Fast2SMS expects bare 10-digit Indian number.
        digits = ''.join(ch for ch in phone if ch.isdigit())
        if digits.startswith('91') and len(digits) == 12:
            digits = digits[2:]
        if len(digits) != 10:
            return False, 'Invalid Indian phone number (need 10 digits)'
        # Quick SMS route ('q') — works without OTP-route website verification.
        # Uses transactional-style message; no template approval needed.
        message = f'Your Workmate4u verification code is {otp}. Valid for 10 minutes. Do not share this code with anyone.'
        resp = requests.post(
            'https://www.fast2sms.com/dev/bulkV2',
            headers={'authorization': api_key, 'Content-Type': 'application/json'},
            json={
                'route': 'q',
                'message': message,
                'language': 'english',
                'flash': 0,
                'numbers': digits,
            },
            timeout=10,
        )
        data = resp.json() if resp.headers.get('Content-Type', '').startswith('application/json') else {}
        if resp.status_code == 200 and data.get('return') is True:
            return True, 'sent'
        # Log the real provider response for debugging, but return a
        # user-friendly generic message — provider-internal text like
        # "complete website verification" is not actionable for end users.
        provider_msg = data.get('message') or f'HTTP {resp.status_code}'
        print(f"[SMS-OTP-PROVIDER-ERR] phone={phone} status={resp.status_code} body={resp.text[:500]}", flush=True)
        # Surface provider message in dev/staging to aid debugging; production users see generic.
        if os.environ.get('SMS_DEBUG', '').lower() in ('1', 'true', 'yes'):
            return False, f'SMS provider: {provider_msg}'
        return False, 'OTP service is temporarily unavailable. Please try again in a few minutes.'
    except Exception as e:
        print(f"[SMS-OTP-ERR] {e}", flush=True)
        return False, 'SMS service unavailable, try again'


@app.route('/api/auth/send-phone-otp', methods=['POST'])
@require_auth
@rate_limit('3 per minute')
def send_phone_otp():
    """Generate + send a 6-digit OTP to the user's phone.
    Body: {phone?: string}  — if omitted, uses the phone already on the user record.
    """
    try:
        data = request.get_json(silent=True) or {}
        raw_phone = data.get('phone') or ''
        user_id = request.user_id

        user = get_user_by_id(user_id)
        if not user:
            return jsonify({'success': False, 'message': 'User not found'}), 404

        phone = _normalize_phone(raw_phone) or _normalize_phone(user.get('phone'))
        if not phone:
            return jsonify({'success': False, 'message': 'Phone number is required'}), 400

        # Generate 6-digit OTP
        otp = ''.join(secrets.choice('0123456789') for _ in range(6))
        expires_at = datetime.datetime.now() + datetime.timedelta(minutes=10)

        with get_db() as (cursor, conn):
            # Ensure phone_otps table exists (defensive — covers DBs that pre-date the migration)
            try:
                cursor.execute('''
                    CREATE TABLE IF NOT EXISTS phone_otps (
                        id SERIAL PRIMARY KEY,
                        user_id VARCHAR(20) NOT NULL,
                        phone VARCHAR(20) NOT NULL,
                        otp VARCHAR(10) NOT NULL,
                        attempts INT DEFAULT 0,
                        used BOOLEAN DEFAULT FALSE,
                        created_at TIMESTAMP DEFAULT NOW(),
                        expires_at TIMESTAMP NOT NULL
                    )
                ''')
            except Exception as _e:
                print(f"[PHONE-OTP] table create check: {_e}", flush=True)
            # Invalidate prior unused OTPs for this user
            cursor.execute(f"UPDATE phone_otps SET used = TRUE WHERE user_id = {PH} AND used = FALSE", (user_id,))
            cursor.execute(
                f"INSERT INTO phone_otps (user_id, phone, otp, expires_at) VALUES ({PH}, {PH}, {PH}, {PH})",
                (user_id, phone, otp, expires_at),
            )

        ok, msg = _send_sms_otp(phone, otp)
        if not ok:
            return jsonify({'success': False, 'message': msg}), 502

        masked = phone[:3] + '****' + phone[-2:]
        return jsonify({'success': True, 'message': f'OTP sent to {masked}', 'maskedPhone': masked})
    except Exception as e:
        import traceback
        print(f"[PHONE-OTP-ERR] {e}\n{traceback.format_exc()}", flush=True)
        return jsonify({'success': False, 'message': f'Server error: {str(e)[:200]}'}), 500


@app.route('/api/auth/verify-phone-otp', methods=['POST'])
@require_auth
@rate_limit('10 per minute')
def verify_phone_otp():
    """Verify the 6-digit phone OTP. On success: sets users.phone_verified=TRUE
    and updates users.phone to the verified number."""
    data = request.get_json(silent=True) or {}
    otp = (data.get('otp') or '').strip()
    if not otp or not otp.isdigit() or len(otp) != 6:
        return jsonify({'success': False, 'message': 'Enter the 6-digit OTP'}), 400

    user_id = request.user_id
    try:
        with get_db() as (cursor, conn):
            cursor.execute(
                f"SELECT id, phone, otp, attempts, used, expires_at FROM phone_otps "
                f"WHERE user_id = {PH} AND used = FALSE ORDER BY id DESC LIMIT 1",
                (user_id,),
            )
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'No OTP requested. Tap Send OTP first.'}), 400
            # Support both RealDictCursor (PG) and tuple cursor (SQLite)
            if isinstance(row, dict):
                rec = {
                    'id': row['id'], 'phone': row['phone'], 'otp': row['otp'],
                    'attempts': row.get('attempts') or 0, 'used': row['used'],
                    'expires_at': row['expires_at'],
                }
            else:
                rec = {
                    'id': row[0], 'phone': row[1], 'otp': row[2],
                    'attempts': row[3] or 0, 'used': row[4], 'expires_at': row[5],
                }
            if rec['attempts'] >= 5:
                cursor.execute(f"UPDATE phone_otps SET used = TRUE WHERE id = {PH}", (rec['id'],))
                return jsonify({'success': False, 'message': 'Too many attempts. Request a new OTP.'}), 400
            # Compare expiry — handle both datetime and string
            exp = rec['expires_at']
            if isinstance(exp, str):
                try:
                    exp = datetime.datetime.fromisoformat(exp)
                except Exception:
                    exp = None
            if exp and datetime.datetime.now() > exp:
                cursor.execute(f"UPDATE phone_otps SET used = TRUE WHERE id = {PH}", (rec['id'],))
                return jsonify({'success': False, 'message': 'OTP expired. Request a new one.'}), 400
            if rec['otp'] != otp:
                cursor.execute(f"UPDATE phone_otps SET attempts = attempts + 1 WHERE id = {PH}", (rec['id'],))
                return jsonify({'success': False, 'message': 'Incorrect OTP'}), 400

            # Success
            cursor.execute(f"UPDATE phone_otps SET used = TRUE WHERE id = {PH}", (rec['id'],))
            cursor.execute(
                f"UPDATE users SET phone = {PH}, phone_verified = TRUE WHERE id = {PH}",
                (rec['phone'], user_id),
            )

        user = get_user_by_id(user_id)
        return jsonify({'success': True, 'message': 'Phone verified', 'user': user_to_response(user)})
    except Exception as e:
        import traceback
        print(f"[VERIFY-PHONE-OTP-ERR] {e}\n{traceback.format_exc()}", flush=True)
        return jsonify({'success': False, 'message': f'Server error: {str(e)[:200]}'}), 500


@app.route('/api/auth/verify-otp', methods=['POST'])
@rate_limit('5 per minute')
def verify_otp():
    """Verify OTP for password reset"""
    data = request.get_json()
    reset_token = data.get('resetToken', '')
    otp = data.get('otp', '')
    
    if not reset_token or not otp:
        return jsonify({'success': False, 'message': 'Reset token and OTP required'}), 400
    
    with get_db() as (cursor, conn):
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        cursor.execute(f'''
            SELECT * FROM password_resets 
            WHERE token = {PH} AND otp = {PH} AND used = {PH} AND expires_at > {PH}
        ''', (reset_token, otp, False if config.USE_POSTGRES else 0, now))
        
        reset_record = cursor.fetchone()
        if not reset_record:
            return jsonify({'success': False, 'message': 'Invalid or expired OTP'}), 400
        
        # Mark OTP as verified so reset_password can confirm the step was completed
        cursor.execute(f'UPDATE password_resets SET otp_verified = {PH} WHERE token = {PH}',
                       (True if config.USE_POSTGRES else 1, reset_token))
    
    return jsonify({
        'success': True,
        'message': 'OTP verified',
        'resetToken': reset_token
    })


@app.route('/api/auth/reset-password', methods=['POST'])
@rate_limit('5 per minute')
def reset_password():
    """Reset password with verified token"""
    data = request.get_json()
    reset_token = data.get('resetToken', '')
    new_password = data.get('newPassword', '')
    
    if not reset_token or not new_password:
        return jsonify({'success': False, 'message': 'Reset token and new password required'}), 400
    
    # Validate password
    is_valid, message = validate_password(new_password)
    if not is_valid:
        return jsonify({'success': False, 'message': message}), 400
    
    with get_db() as (cursor, conn):
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        
        # Get reset record — also require that OTP was actually verified
        cursor.execute(f'''
            SELECT * FROM password_resets 
            WHERE token = {PH} AND used = {PH} AND otp_verified = {PH} AND expires_at > {PH}
        ''', (reset_token, False if config.USE_POSTGRES else 0, True if config.USE_POSTGRES else 1, now))
        
        reset_record = cursor.fetchone()
        if not reset_record:
            return jsonify({'success': False, 'message': 'Invalid or expired reset token. Please verify your OTP first.'}), 400
        
        reset_record = dict_from_row(reset_record)
        
        # Update password
        password_hash = generate_password_hash(new_password, method='pbkdf2:sha256')
        cursor.execute(f'UPDATE users SET password_hash = {PH} WHERE id = {PH}', 
                       (password_hash, reset_record['user_id']))
        
        # Mark token as used
        cursor.execute(f'UPDATE password_resets SET used = {PH} WHERE token = {PH}', 
                       (True if config.USE_POSTGRES else 1, reset_token))
    
    return jsonify({
        'success': True,
        'message': 'Password reset successful'
    })


# ========================================
# API ROUTES - USER PROFILE
# ========================================

@app.route('/api/user/profile', methods=['PUT'])
@require_auth
def update_profile():
    """Update user profile"""
    data = request.get_json(silent=True) or {}
    _ensure_bio_skills_columns()
    _ensure_terms_columns()
    import json as _json_profile

    current_user_row = get_user_by_id(request.user_id)
    if is_confirmed_underage_user(current_user_row) and 'dob' not in data:
        return jsonify({'success': False, 'message': MIN_AGE_ERROR_MESSAGE}), 403

    _ensure_gender_column()
    allowed_fields = ['name', 'phone', 'email', 'profile_photo', 'dob', 'bio', 'gender',
                      'terms_accepted_at', 'terms_version', 'location_tracking_consent']
    updates = {k: v for k, v in data.items() if k in allowed_fields}

    # Skills: stored as JSON string in the DB
    if 'skills' in data and isinstance(data['skills'], list):
        submitted_skills = [str(s).strip() for s in data['skills'] if str(s).strip()]
        _K_SENSITIVE = {'cleaning', 'cooking', 'plumbing', 'electrical', 
                        'carpentry', 'pet care', 'babysitting', 'elder care'}
        _K_VEHICLE = {'delivery', 'driving', 'moving & packing', 'moving & packaging'}
        try:
            with get_db() as (cursor, _):
                cursor.execute(f"SELECT physical_verification_status, vehicle_verification_status, skills FROM users WHERE id = {PH}", (str(request.user_id),))
                u_row = dict_from_row(cursor.fetchone()) or {}
                is_phy_verified = (u_row.get('physical_verification_status') == 'verified')
                is_veh_verified = (u_row.get('vehicle_verification_status') == 'verified')
                
                existing_user_skills = []
                if u_row.get('skills'):
                    try:
                        existing_user_skills = _json_profile.loads(u_row['skills']) if isinstance(u_row['skills'], str) else list(u_row['skills'])
                    except Exception:
                        existing_user_skills = [s.strip() for s in str(u_row['skills']).split(',') if s.strip()]
                existing_user_skills_lower = {s.lower() for s in existing_user_skills}
                
                if not is_phy_verified:
                    sensitive_added = [s for s in submitted_skills if s.lower() in _K_SENSITIVE and s.lower() not in existing_user_skills_lower]
                    if sensitive_added:
                        return jsonify({
                            'success': False,
                            'message': f'Sensitive skills ({", ".join(sensitive_added)}) require onboarding verification by Admin and cannot be saved directly.'
                        }), 400

                if not is_veh_verified:
                    vehicle_added = [s for s in submitted_skills if s.lower() in _K_VEHICLE and s.lower() not in existing_user_skills_lower]
                    if vehicle_added:
                        return jsonify({
                            'success': False,
                            'message': f'Vehicle skills ({", ".join(vehicle_added)}) require vehicle verification (Driving License & RC) and cannot be saved directly.'
                        }), 400
        except Exception as se:
            print(f"[Skills Validation Warning] {se}")
        updates['skills'] = _json_profile.dumps(submitted_skills)

    # Validate DOB / age if provided (must be 18+)
    if 'dob' in updates:
        dob_ok, normalized_dob, dob_err = validate_adult_dob(updates['dob'])
        if not dob_ok:
            return jsonify({'success': False, 'message': dob_err}), 400
        updates['dob'] = normalized_dob

    if 'terms_accepted_at' in updates and 'terms_version' not in updates:
        updates['terms_version'] = TERMS_VERSION
    if 'location_tracking_consent' in updates:
        updates['location_tracking_consent'] = bool(updates['location_tracking_consent'])

    # Validate email uniqueness if changing email
    if 'email' in updates:
        new_email = updates['email'].strip().lower()
        if not new_email or '@' not in new_email:
            return jsonify({'success': False, 'message': 'Invalid email address'}), 400
        existing = get_user_by_email(new_email)
        if existing and existing['id'] != request.user_id:
            return jsonify({'success': False, 'message': 'Email already in use'}), 400
        updates['email'] = new_email

    # Validate phone uniqueness if changing phone
    # Allows 1 Poster account + up to 1 Partner account per category (max 4 Partner categories)
    if 'phone' in updates:
        new_phone = (updates['phone'] or '').strip()
        if new_phone:
            current_user = get_user_by_id(request.user_id)
            current_phone = (current_user.get('phone') or '').strip() if current_user else ''
            if new_phone != current_phone:
                _app_hdr = (request.headers.get('X-App-Type') or data.get('appType') or '').strip().lower()
                _target_cat = (current_user.get('partner_category') or data.get('partnerCategory') or '').strip().lower() if current_user else ''
                _scope_app = 'partner' if (_app_hdr == 'partner' or bool(_target_cat)) else 'poster'
                with get_db() as (cursor, _ph_check):
                    ok_dup, dup_msg = _check_identity_duplicates(
                        cursor,
                        request.user_id,
                        phone=new_phone,
                        app_type=_scope_app,
                        target_category=_target_cat,
                    )
                    if not ok_dup:
                        return jsonify({'success': False, 'message': dup_msg}), 409
        updates['phone'] = new_phone or None

    if 'profile_photo' in updates and updates.get('profile_photo'):
        if len(updates['profile_photo']) > 2800000:
            return jsonify({'success': False, 'message': 'Photo too large. Max 2MB.'}), 400

    if not updates:
        return jsonify({'success': False, 'message': 'No valid fields to update'}), 400
    
    with get_db() as (cursor, conn):
        set_parts = [f"{k} = {PH}" for k in updates.keys()]
        set_clause = ', '.join(set_parts)
        values = list(updates.values()) + [request.user_id]
        
        cursor.execute(f'UPDATE users SET {set_clause} WHERE id = {PH}', values)
    
    user = get_user_by_id(request.user_id)
    
    return jsonify({
        'success': True,
        'message': 'Profile updated',
        'user': user_to_response(user)
    })


@app.route('/api/user/device-token', methods=['POST'])
@require_auth
def save_device_token():
    """Save or refresh the user's FCM device token scoped by app_type ('poster' | 'partner')."""
    _ensure_fcm_token_column()
    body = request.get_json() or {}
    token = body.get('token', '').strip()
    app_type = _extract_app_type(body) if (body.get('appType') or body.get('app_type') or request.headers.get('X-App-Type')) else getattr(request, 'app_type', 'poster')
    if not token:
        return jsonify({'success': False, 'message': 'token required'}), 400
    try:
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        with get_db() as (cursor, conn):
            cursor.execute(
                f'UPDATE push_subscriptions SET fcm_token = NULL WHERE fcm_token = {PH} AND app_type = {PH} AND user_id != {PH}',
                (token, app_type, str(request.user_id)),
            )
            cursor.execute(
                f'''
                INSERT INTO push_subscriptions (user_id, app_type, subscription_json, fcm_token, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH})
                ON CONFLICT (user_id, app_type)
                DO UPDATE SET fcm_token = EXCLUDED.fcm_token
                ''',
                (str(request.user_id), app_type, '{}', token, now),
            )
            if app_type == 'poster':
                cursor.execute(
                    f'UPDATE users SET fcm_token = NULL WHERE fcm_token = {PH} AND id != {PH}',
                    (token, request.user_id),
                )
                cursor.execute(
                    f'UPDATE users SET fcm_token = {PH} WHERE id = {PH}',
                    (token, request.user_id),
                )
            conn.commit()
        return jsonify({'success': True, 'appType': app_type})
    except Exception as e:
        print(f'[FCM] device-token save error: {e}')
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/user/location', methods=['POST'])
@require_auth
def update_user_location():
    """Save the user's last known GPS coordinates for proximity-based notifications."""
    _ensure_user_location_columns()
    body = request.get_json() or {}
    lat = body.get('lat')
    lng = body.get('lng')
    if lat is None or lng is None:
        return jsonify({'success': False, 'message': 'lat and lng required'}), 400
    try:
        lat = float(lat)
        lng = float(lng)
    except (TypeError, ValueError):
        return jsonify({'success': False, 'message': 'lat and lng must be numbers'}), 400
    import datetime as _dt
    now_ts = _dt.datetime.now(_dt.timezone.utc).isoformat()
    try:
        with get_db() as (cursor, conn):
            try:
                cursor.execute(
                    f'UPDATE users SET last_lat = {PH}, last_lng = {PH}, '
                    f'last_location_updated_at = {PH} WHERE id = {PH}',
                    (lat, lng, now_ts, request.user_id)
                )
            except Exception as col_err:
                # Self-heal missing column on deployments where it wasn't migrated yet
                if 'last_location_updated_at' in str(col_err):
                    conn.rollback()
                    try:
                        if USE_POSTGRES:
                            cursor.execute(
                                'ALTER TABLE users ADD COLUMN IF NOT EXISTS last_location_updated_at TEXT'
                            )
                            conn.commit()
                            cursor.execute(
                                f'UPDATE users SET last_lat = {PH}, last_lng = {PH}, '
                                f'last_location_updated_at = {PH} WHERE id = {PH}',
                                (lat, lng, now_ts, request.user_id)
                            )
                        else:
                            cursor.execute(
                                f'UPDATE users SET last_lat = {PH}, last_lng = {PH} WHERE id = {PH}',
                                (lat, lng, request.user_id)
                            )
                    except Exception:
                        conn.rollback()
                        cursor.execute(
                            f'UPDATE users SET last_lat = {PH}, last_lng = {PH} WHERE id = {PH}',
                            (lat, lng, request.user_id)
                        )
                else:
                    raise
            conn.commit()
        return jsonify({'success': True})
    except Exception as e:
        print(f'[Location] save error: {e}')
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/user/change-password', methods=['POST'])
@require_auth
def change_password():
    """Change password for authenticated user"""
    data = request.get_json()
    current_password = data.get('currentPassword', '')
    new_password = data.get('newPassword', '')
    
    if not current_password or not new_password:
        return jsonify({'success': False, 'message': 'Current and new password required'}), 400
    
    # Validate new password
    is_valid, message = validate_password(new_password)
    if not is_valid:
        return jsonify({'success': False, 'message': message}), 400
    
    # Verify current password
    user = get_user_by_id(request.user_id)
    if not check_password_hash(user['password_hash'], current_password):
        return jsonify({'success': False, 'message': 'Current password is incorrect'}), 401
    
    # Update password
    with get_db() as (cursor, conn):
        password_hash = generate_password_hash(new_password, method='pbkdf2:sha256')
        cursor.execute(f'UPDATE users SET password_hash = {PH} WHERE id = {PH}', 
                       (password_hash, request.user_id))
    
    return jsonify({
        'success': True,
        'message': 'Password changed successfully'
    })


# ========================================
# API ROUTES - TASKS
# ========================================

@app.route('/api/tasks', methods=['GET'])
def get_tasks():
    """Get all active tasks (non-expired) with optional pagination and filtering"""
    import datetime
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    
    # Pagination params
    page = request.args.get('page', type=int)
    limit = request.args.get('limit', request.args.get('per_page', 20, type=int), type=int)
    limit = min(max(limit, 1), 100)  # clamp 1-100

    # Sort param: 'newest' (default) or 'expiry' (soonest-expiring first)
    sort_param = request.args.get('sort', 'newest').strip().lower()

    # Filter params
    category_filter = request.args.get('category', '').strip()
    max_budget = request.args.get('max_budget', type=float)
    min_budget = request.args.get('min_budget', type=float)
    lat = request.args.get('lat', type=float)
    lng = request.args.get('lng', type=float)
    radius_km = request.args.get('radius', type=float)
    # Exclude tasks posted by a specific user (e.g. the browsing user's own tasks)
    exclude_poster_id = request.args.get('exclude_poster_id', '').strip()
    # When true, only return tasks expiring within the next 5 hours (Expiring Soon browse)
    expiring_soon = request.args.get('expiring_soon', '').strip().lower() in ('1', 'true')
    
    # Throttle cleanup: run at most once every 5 minutes per process
    global _last_cleanup_time
    try:
        _now_dt = datetime.datetime.now(datetime.timezone.utc)
        if _last_cleanup_time is None or (_now_dt - _last_cleanup_time).total_seconds() > 300:
            _last_cleanup_time = _now_dt
            try:
                cleanup_old_tasks()
            except Exception:
                pass
    except Exception:
        pass
    
    for _dl_attempt in range(2):
        try:
            with get_db() as (cursor, conn):
                # Build WHERE clause with optional filters
                base_where = f"WHERE t.status = 'active' AND t.expires_at > {PH}"
                base_params = [now]

                if exclude_poster_id:
                    base_where += f" AND t.posted_by != {PH}"
                    base_params.append(exclude_poster_id)

                if expiring_soon:
                    # Only tasks expiring within the next 5 hours
                    import datetime as _dt2
                    cutoff = (_dt2.datetime.now(_dt2.timezone.utc)
                              + _dt2.timedelta(hours=5)).isoformat()
                    base_where += f" AND t.expires_at <= {PH}"
                    base_params.append(cutoff)

                if category_filter and category_filter != 'all':
                    base_where += f" AND t.category = {PH}"
                    base_params.append(category_filter)
                if max_budget is not None:
                    base_where += f" AND t.price <= {PH}"
                    base_params.append(max_budget)
                if min_budget is not None:
                    base_where += f" AND t.price >= {PH}"
                    base_params.append(min_budget)
                if lat is not None and lng is not None and radius_km is not None:
                    # Haversine formula — filter physical tasks within radius_km of user's location,
                    # while keeping remote freelancer tasks (which do not require a physical location).
                    base_where += f"""
                        AND (
                            (
                                t.location_lat IS NOT NULL AND t.location_lng IS NOT NULL
                                AND (6371 * acos(LEAST(1.0,
                                    cos(radians({PH})) * cos(radians(t.location_lat)) *
                                    cos(radians(t.location_lng) - radians({PH})) +
                                    sin(radians({PH})) * sin(radians(t.location_lat))
                                ))) <= {PH}
                            )
                            OR (
                                (t.location_lat IS NULL OR t.location_lng IS NULL)
                                AND LOWER(COALESCE(t.category, '')) IN (
                                    'freelancer', 'freelance',
                                    'graphic_design', 'graphic-design',
                                    'web_app_tech', 'web-app-tech',
                                    'video_audio_editing', 'video-audio-editing',
                                    'digital_marketing', 'digital-marketing',
                                    'business_admin', 'business-admin'
                                )
                            )
                        )"""
                    base_params.extend([lat, lng, lat, radius_km])

                if page is not None:
                    # Paginated mode
                    cursor.execute(f'SELECT COUNT(*) as total FROM tasks t {base_where}', tuple(base_params))
                    total = dict_from_row(cursor.fetchone())['total']

                    offset = (page - 1) * limit
                    cursor.execute(f'''
                        SELECT t.id, t.title, t.description, t.category,
                               t.location_lat, t.location_lng, t.location_address,
                               t.drop_location_lat, t.drop_location_lng, t.drop_location_address,
                               t.price, t.service_charge, t.posted_by, t.posted_at, t.expires_at, t.status,
                               COALESCE(u.name, 'Anonymous') AS poster_name,
                               COALESCE(u.rating, 5.0)       AS poster_rating,
                               COALESCE(u.tasks_posted, 0)   AS poster_tasks
                        FROM tasks t
                        LEFT JOIN users u ON u.id = t.posted_by
                        {base_where}
                        ORDER BY {'t.expires_at ASC' if sort_param == 'expiry' else 't.posted_at DESC'}
                        LIMIT {PH} OFFSET {PH}
                    ''', tuple(base_params) + (limit, offset))
                else:
                    # Legacy: return all active (with safety limit), single JOIN
                    total = None
                    cursor.execute(f'''
                        SELECT t.id, t.title, t.description, t.category,
                               t.location_lat, t.location_lng, t.location_address,
                               t.drop_location_lat, t.drop_location_lng, t.drop_location_address,
                               t.price, t.service_charge, t.posted_by, t.posted_at, t.expires_at, t.status,
                               COALESCE(u.name, 'Anonymous') AS poster_name,
                               COALESCE(u.rating, 5.0)       AS poster_rating,
                               COALESCE(u.tasks_posted, 0)   AS poster_tasks
                        FROM tasks t
                        LEFT JOIN users u ON u.id = t.posted_by
                        {base_where}
                        ORDER BY {'t.expires_at ASC' if sort_param == 'expiry' else 't.posted_at DESC'}
                        LIMIT 200
                    ''', tuple(base_params))

                rows = cursor.fetchall()
                _uid_for_meta = getattr(request, 'user_id', None)
                _browse_app_meta = _get_applicants_meta(
                    cursor,
                    [dict_from_row(r).get('id') for r in rows],
                    _uid_for_meta,
                )

                task_list = []
                for row in rows:
                    task = dict_from_row(row)
                    _norm_p = normalize_repair_visit_price(task.get('category'), task['price'])
                    _is_2s = _is_photography_category(task.get('category')) and float(_norm_p or 0) >= 2000.0
                    _tid_s = str(task['id'])
                    task_list.append({
                        'id': task['id'],
                        'title': task['title'],
                        'description': task['description'],
                        'category': task['category'],
                        'applicants_count': _browse_app_meta.get(_tid_s, (0, False))[0],
                        'has_applied': _browse_app_meta.get(_tid_s, (0, False))[1],
                        'location': {
                            'lat': task['location_lat'],
                            'lng': task['location_lng'],
                            'address': task['location_address']
                        },
                        'drop_location': {
                            'lat': task['drop_location_lat'],
                            'lng': task['drop_location_lng'],
                            'address': task.get('drop_location_address') or ''
                        } if (task.get('drop_location_lat') or task.get('drop_location_address')) else None,
                        'drop_address': task.get('drop_location_address') or '',
                        'drop_location_address': task.get('drop_location_address') or '',
                        'price': _norm_p,
                        'service_charge': float(task.get('service_charge') or 0),
                        'is_two_stage_escrow': _is_2s,
                        'care_details': _parse_care_json(task.get('care_details')),
                        'care_logs': _parse_care_json(task.get('care_logs'), []),
                        'postedBy': {
                            'id': task.get('posted_by'),
                            'name': task['poster_name'],
                            'rating': float(task['poster_rating']),
                            'tasksPosted': int(task['poster_tasks'])
                        },
                        'postedAt': task['posted_at'],
                        'expiresAt': task['expires_at'],
                        'status': task['status']
                    })

            response = {'success': True, 'tasks': task_list}
            if total is not None:
                response['pagination'] = {
                    'page': page,
                    'limit': limit,
                    'total': total,
                    'totalPages': (total + limit - 1) // limit if limit else 1
                }
            return jsonify(response)

        except Exception as e:
            err = str(e).lower()
            if _dl_attempt == 0 and ('deadlock' in err or 'could not serialize' in err):
                print(f"[GET /api/tasks] Transient lock retry after: {e}")
                time.sleep(0.15)
                continue
            print(f"[GET /api/tasks] Error: {e}")
            import traceback
            traceback.print_exc()
            if any(k in err for k in ['could not connect', 'connection', 'timeout', 'server closed', 'operationalerror', 'database']):
                return jsonify({
                    'success': True,
                    'tasks': [],
                    'stale': True,
                    'message': 'Server is warming up. Showing empty task list temporarily.'
                }), 200
            return jsonify({
                'success': False,
                'message': 'Failed to load tasks. Please try again.'
            }), 500


@app.route('/api/tasks/category-counts', methods=['GET'])
def get_category_counts():
    """Get count of active (non-expired) tasks grouped by category"""
    import datetime
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT LOWER(category) as category, COUNT(*) as count
                FROM tasks
                WHERE status = 'active' AND expires_at > {PH}
                GROUP BY LOWER(category)
            ''', (now,))
            rows = cursor.fetchall()
            counts = {}
            for row in rows:
                r = dict_from_row(row)
                counts[r['category']] = r['count']
        return jsonify({'success': True, 'counts': counts})
    except Exception as e:
        print(f"[GET /api/tasks/category-counts] Error: {e}")
        err = str(e).lower()
        if any(k in err for k in ['could not connect', 'connection', 'timeout', 'server closed', 'operationalerror', 'database']):
            return jsonify({'success': True, 'counts': {}, 'stale': True}), 200
        return jsonify({'success': False, 'message': 'Failed to load category counts.'}), 500


@app.route('/api/tasks', methods=['POST'])
@require_auth
def create_task():
    """Create a new task"""
    try:
        print('='*60)
        print('🚀 POST /api/tasks - Task creation endpoint called')
        print(f'   User ID: {request.user_id}')
        
        # Check phone number is set (required for task helpers to contact poster)
        user_check = get_user_by_id(request.user_id)
        if is_confirmed_underage_user(user_check):
            return jsonify({'success': False, 'message': MIN_AGE_ERROR_MESSAGE}), 403
        if user_check and not user_check.get('phone'):
            return jsonify({'success': False, 'message': 'Please add your phone number in Profile before posting tasks. It is required so task helpers can contact you.', 'needsPhone': True}), 400

        # KYC must be verified to post tasks
        kyc_status_post = (user_check.get('kyc_status') if user_check else None) or 'none'
        if kyc_status_post not in ('approved', 'verified'):
            return jsonify({
                'success': False,
                'message': 'KYC verification is required before posting tasks. Please complete KYC in your Profile.',
                'needsKyc': True,
                'kycStatus': kyc_status_post
            }), 403

        # Block task posting when wallet is in debt (negative balance)
        poster_wallet = get_or_create_wallet(request.user_id)
        poster_balance = float(poster_wallet.get('balance', 0))
        if poster_balance < 0:
            return jsonify({
                'success': False,
                'message': f'Your wallet has a negative balance of ₹{abs(poster_balance):.2f}. Please top up to clear your debt before posting tasks.',
                'debtSuspended': True,
                'debtAmount': abs(poster_balance)
            }), 403

        data = request.get_json()
        print(f'   Raw request data: {data}')
        
        required = ['title', 'description', 'category', 'price']
        for field in required:
            if not data.get(field):
                print(f"⚠️ Task creation failed: missing required field '{field}'")
                print(f'   Available fields: {list(data.keys())}')
                return jsonify({'success': False, 'message': f'{field} is required'}), 400

        _cat_norm = str(data.get('category', '')).strip().lower()
        if _cat_norm in ('grocery', 'groceries', 'shopping') and not data.get('is_prepaid'):
            return jsonify({
                'success': False,
                'message': 'Grocery and Shopping tasks require upfront payment at checkout before posting.',
                'requiresPrepaidCheckout': True,
            }), 400
        
        # Input length validation
        if len(str(data.get('title', ''))) > 200:
            return jsonify({'success': False, 'message': 'Title max 200 characters'}), 400
        if len(str(data.get('description', ''))) > 5000:
            return jsonify({'success': False, 'message': 'Description max 5000 characters'}), 400
        
        # Price validation (no arbitrary minimum/maximum budget cap)
        try:
            price = float(data['price'])
            if price <= 0:
                return jsonify({'success': False, 'message': 'Price must be greater than ₹0'}), 400
        except (ValueError, TypeError):
            return jsonify({'success': False, 'message': 'Invalid price'}), 400

        # Spam / fraud content screening
        allowed, reason = screen_task_content(data.get('title', ''), data.get('description', ''), data.get('category', ''))
        if not allowed:
            print(f"🚫 Task rejected by content policy: {reason}")
            try:
                # Best-effort flag: increment a counter so admins can spot repeat offenders
                with get_db() as (cursor, conn):
                    try:
                        cursor.execute(f"ALTER TABLE users ADD COLUMN IF NOT EXISTS spam_attempts INTEGER DEFAULT 0")
                        conn.commit()
                    except Exception:
                        conn.rollback()
                    try:
                        cursor.execute(f"UPDATE users SET spam_attempts = COALESCE(spam_attempts, 0) + 1 WHERE id = {PH}", (request.user_id,))
                        conn.commit()
                    except Exception:
                        conn.rollback()
            except Exception as _e:
                print(f"   (spam_attempts increment failed: {_e})")
            return jsonify({
                'success': False,
                'message': 'This task violates our content policy and cannot be posted. ' + reason + ' If you believe this is a mistake, please contact support.',
                'policyViolation': True,
                'reason': reason
            }), 422

        # Soft-flag (post still goes through, but admin sees it for review)
        soft_flagged, soft_reason = flag_task_content(data.get('title', ''), data.get('description', ''))
        if soft_flagged:
            print(f"⚠️  Task flagged for admin review: {soft_reason}")

        print(f"📝 Creating task: '{data.get('title')}'")
        print(f"   Category: {data.get('category')}")
        print(f"   Description: {data.get('description')}")
        print(f"   Price: {data.get('price')}")
        print(f"   Location: {data.get('location')}")
        
        # Service charge removed completely (always 0.0; platform fee is handled separately)
        service_charge = 0.0
        print(f"   Total Display Value: ₹{float(data.get('price'))}")

        # Ensure optional metadata columns BEFORE opening the INSERT transaction
        # so ALTER TABLE never deadlocks on a second DB connection.
        if (
            (_is_photography_category(data.get('category')) and float(data.get('price') or 0) >= 2000.0)
            or bool(data.get('is_two_stage_escrow'))
        ):
            _ensure_photography_escrow_columns()
        if _is_care_category(data.get('category')) or data.get('care_details'):
            _ensure_care_service_columns()

        with get_db() as (cursor, conn):
            posted_at = datetime.datetime.now(datetime.timezone.utc).isoformat()
            expires_at = (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=24)).isoformat()
            
            location = data.get('location', {})
            drop_location = data.get('dropLocation') or data.get('drop_location') or {}
            if not isinstance(drop_location, dict):
                drop_location = {}
            drop_addr_val = (
                drop_location.get('address') or
                data.get('drop_location_address') or
                data.get('delivery_address') or
                data.get('drop_address') or
                data.get('dropAddress') or
                data.get('to_address')
            )
            if not drop_addr_val and location.get('address'):
                m_drop_extracted = re.search(r'Drop:\s*(.+?)(?:\n|$)', str(location.get('address')), re.IGNORECASE)
                if m_drop_extracted:
                    drop_addr_val = m_drop_extracted.group(1).strip()

            pickup_addr_val = (
                data.get('pickup_address') or
                data.get('pickupAddress') or
                data.get('pickup_addr') or
                data.get('from_address')
            )
            if not pickup_addr_val and location.get('address'):
                m_pickup_extracted = re.search(r'Pickup:\s*(.+?)(?:\n|$)', str(location.get('address')), re.IGNORECASE)
                if m_pickup_extracted:
                    pickup_addr_val = m_pickup_extracted.group(1).strip()

            final_loc_address = pickup_addr_val if pickup_addr_val else (location.get('address', '') or '')
            
            print(f"   Posted at: {posted_at}")
            print(f"   Expires at: {expires_at}")

            # Lazily ensure flag_reason column exists (used for admin soft-flag review)
            try:
                cursor.execute("ALTER TABLE tasks ADD COLUMN IF NOT EXISTS flag_reason TEXT")
                conn.commit()
            except Exception:
                try: conn.rollback()
                except Exception: pass

            # Insert task and get its ID in one atomic operation (RETURNING avoids
            # lastval() race with other concurrent sequences on the same connection).
            print('   Executing INSERT query...')
            _order_type_val = (data.get('orderType') or data.get('order_type') or '').strip() or (
                'vehicle_service' if str(data.get('category') or '').strip().lower() == 'vehicle' else None
            )
            if config.USE_POSTGRES:
                cursor.execute(f'''
                    INSERT INTO tasks (title, description, category, order_type, location_lat, location_lng,
                                      location_address, drop_location_lat, drop_location_lng, drop_location_address,
                                      price, service_charge, posted_by, posted_at, expires_at, status, flag_reason)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'active', {PH})
                    RETURNING id
                ''', (
                    html_escape(data['title']),
                    html_escape(data['description']),
                    html_escape(data['category']),
                    _order_type_val,
                    location.get('lat'),
                    location.get('lng'),
                    html_escape(final_loc_address or ''),
                    drop_location.get('lat') if drop_location else None,
                    drop_location.get('lng') if drop_location else None,
                    html_escape(drop_addr_val or '') if drop_addr_val else None,
                    data['price'],
                    service_charge,
                    request.user_id,
                    posted_at,
                    expires_at,
                    soft_reason if soft_flagged else None
                ))
                result = cursor.fetchone()
                task_id = result['id'] if result else None
            else:
                cursor.execute(f'''
                    INSERT INTO tasks (title, description, category, order_type, location_lat, location_lng,
                                      location_address, drop_location_lat, drop_location_lng, drop_location_address,
                                      price, service_charge, posted_by, posted_at, expires_at, status, flag_reason)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'active', {PH})
                ''', (
                    html_escape(data['title']),
                    html_escape(data['description']),
                    html_escape(data['category']),
                    _order_type_val,
                    location.get('lat'),
                    location.get('lng'),
                    html_escape(final_loc_address or ''),
                    drop_location.get('lat') if drop_location else None,
                    drop_location.get('lng') if drop_location else None,
                    html_escape(drop_addr_val or '') if drop_addr_val else None,
                    data['price'],
                    service_charge,
                    request.user_id,
                    posted_at,
                    expires_at,
                    soft_reason if soft_flagged else None
                ))
                task_id = cursor.lastrowid
            print(f'   ✅ INSERT query executed successfully, task_id={task_id}')
            
            if not task_id:
                print("❌ Failed to get task ID after insertion")
                return jsonify({'success': False, 'message': 'Failed to create task'}), 500

            # Initialize 2-stage photography escrow metadata when photography booking >= ₹2,000
            try:
                _is_photo_2s = (
                    _is_photography_category(data.get('category'))
                    and float(data.get('price') or 0) >= 2000.0
                )
                if _is_photo_2s or bool(data.get('is_two_stage_escrow')):
                    cursor.execute(
                        f'''
                        UPDATE tasks
                        SET is_two_stage_escrow = {PH}, escrow_stage = {PH}
                        WHERE id = {PH}
                        ''',
                        (True if PH == '%s' else 1, 'pending', task_id),
                    )
            except Exception as _pe_e:
                print(f'⚠️ photography 2-stage init skipped: {_pe_e}')

            # Persist structured Care Services metadata (care_details & emergency_contact)
            try:
                if _is_care_category(data.get('category')) or data.get('care_details'):
                    import json as _care_json
                    _raw_cd = data.get('care_details')
                    _cd_str = _care_json.dumps(_raw_cd) if isinstance(_raw_cd, dict) else (str(_raw_cd) if _raw_cd else None)
                    _ec = str(data.get('emergency_contact') or (_raw_cd.get('emergency_contact') if isinstance(_raw_cd, dict) else '') or '').strip() or None
                    if _cd_str or _ec:
                        cursor.execute(
                            f'''
                            UPDATE tasks
                            SET care_details = {PH}, emergency_contact = {PH}
                            WHERE id = {PH}
                            ''',
                            (_cd_str, _ec, task_id),
                        )
            except Exception as _ce_e:
                print(f'⚠️ care_details persistence skipped: {_ce_e}')
            
            # Update user's tasks_posted count
            print('   Updating user tasks_posted count...')
            cursor.execute(f'UPDATE users SET tasks_posted = tasks_posted + 1 WHERE id = {PH}', 
                           (request.user_id,))
            print('   ✅ User stats updated')
            
            # Create confirmation notification for poster
            import json
            notif_data = json.dumps({
                'type': 'task',
                'label': '👁️ View Task',
                'taskId': task_id
            })
            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (request.user_id, task_id, 'task_posted',
                  'Task Posted! 📋',
                  f'Your task "{html_escape(data["title"])}" has been posted. Budget: ₹{data["price"]}. It will expire in 24 hours.',
                  'unread', notif_data, posted_at))
            
            print(f"✅ Task created successfully with ID: {task_id}")
        
        # FCM push — confirm to poster that their task was posted
        try:
            send_fcm_to_user(
                request.user_id,
                'Task Posted! 📋',
                f'Your task "{data["title"]}" has been posted. Budget: ₹{data["price"]}. It will expire in 24 hours.',
                data={'type': 'task_posted', 'task_id': str(task_id)},
                channel='workmate4u_main',
                app_type='poster',
            )
        except Exception:
            pass

        response = {
            'success': True,
            'message': 'Task created successfully',
            'taskId': task_id
        }
        print(f'   Returning response: {response}')
        print('='*60)

        # Auto-trigger notifications in a daemon thread so the API response
        # is not delayed and works even on older app versions.
        import threading as _notify_thread
        _auto_task_id   = task_id
        _auto_poster_id = request.user_id
        _auto_cat = str(data.get('category') or '').strip().lower()
        _auto_title = str(data.get('title') or '')
        _auto_desc = str(data.get('description') or '')
        _auto_price = float(data.get('price') or 0)
        _auto_lat = location.get('lat')
        _auto_lng = location.get('lng')
        _auto_vtype = str(data.get('vehicleType') or '')
        _auto_brand = str(data.get('brand') or '')
        _auto_slot = str(data.get('slotLabel') or '')
        _auto_material = str(data.get('materialOption') or '')
        _auto_services = data.get('garageServices') if isinstance(data.get('garageServices'), list) else None

        def _run_notifications():
            _do_notify_skill_matched(_auto_task_id, _auto_poster_id)
            _do_notify_nearby(_auto_task_id, _auto_poster_id)
            if _auto_cat == 'vehicle':
                try:
                    from partner_marketplace import notify_garage_partners_for_vehicle_task
                    notify_garage_partners_for_vehicle_task(
                        _auto_task_id,
                        _auto_poster_id,
                        _auto_title,
                        _auto_desc,
                        _auto_price,
                        _auto_lat,
                        _auto_lng,
                        vehicle_type=_auto_vtype,
                        brand=_auto_brand,
                        slot_label=_auto_slot,
                        services=_auto_services,
                        material_option=_auto_material,
                    )
                except Exception as _ge:
                    print(f'[GARAGE] notify error: {_ge}')

        _notify_thread.Thread(
            target=_run_notifications,
            daemon=True,
        ).start()

        return jsonify(response), 201
    
    except Exception as e:
        print(f"❌ Task creation error: {str(e)}")
        print(f"   Error type: {type(e).__name__}")
        import traceback
        traceback.print_exc()
        print('='*60)
        return jsonify({'success': False, 'message': 'Task creation failed. Please try again.'}), 500


@app.route('/api/tasks/<int:task_id>/accept', methods=['POST'])
@require_auth
def accept_task(task_id):
    """Accept a task — all checks + write done in a single DB connection"""
    import json as _json_acc
    try:
        # _ensure_suspension_columns is guarded by a flag; noop after first call
        _ensure_suspension_columns()
        _ensure_photography_escrow_columns()

        poster_id = None
        helper_name = 'Someone'
        task = None

        with get_db() as (cursor, conn):
            # ── 1. Fetch user + partner wallet balance in one query ──────────
            cursor.execute(f'''
                SELECT u.id, u.name, u.phone, u.kyc_status,
                       u.is_suspended, u.suspended_until, u.suspension_reason, u.is_banned,
                       COALESCE(w.balance, 0) AS wallet_balance
                FROM users u
                LEFT JOIN wallets w ON w.user_id = u.id AND w.wallet_role = 'partner'
                WHERE u.id = {PH}
            ''', (request.user_id,))
            user_row = cursor.fetchone()
            if not user_row:
                return jsonify({'success': False, 'message': 'User not found'}), 404
            u = dict_from_row(user_row)

            # ── 2. Phone check ────────────────────────────────────────────────
            if not u.get('phone'):
                return jsonify({
                    'success': False,
                    'message': 'Please add your phone number in Profile before accepting tasks. It is required so the task poster can contact you.',
                    'needsPhone': True
                }), 400

            # ── 3. KYC check ─────────────────────────────────────────────────
            kyc_status_acc = (u.get('kyc_status') or 'none').lower()
            veh_status_acc = (u.get('vehicle_verification_status') or 'none').lower()
            if kyc_status_acc not in ('approved', 'verified') and veh_status_acc != 'verified':
                return jsonify({
                    'success': False,
                    'message': 'KYC verification is required before accepting tasks. Please complete KYC in your Profile.',
                    'needsKyc': True,
                    'kycStatus': kyc_status_acc
                }), 403

            # ── 4. Ban / suspension checks ───────────────────────────────────
            if u.get('is_banned'):
                return jsonify({'success': False, 'message': 'Your account has been permanently banned. Contact support for assistance.'}), 403

            is_suspended = u.get('is_suspended', False)
            sus_until = u.get('suspended_until')
            sus_reason = u.get('suspension_reason', '')

            if is_suspended and not sus_until:
                return jsonify({'success': False, 'message': f'Your account is suspended by admin. Reason: {sus_reason or "Contact support"}'}), 403

            if sus_until:
                try:
                    sus_dt = datetime.datetime.fromisoformat(str(sus_until).replace('Z', '+00:00')) if isinstance(sus_until, str) else sus_until
                    if sus_dt.tzinfo is None:
                        sus_dt = sus_dt.replace(tzinfo=datetime.timezone.utc)
                    if datetime.datetime.now(datetime.timezone.utc) < sus_dt:
                        return jsonify({'success': False, 'message': 'Your account is suspended. Please wait until the suspension period ends.'}), 403
                    else:
                        # Timer expired — clear inline (non-critical)
                        try:
                            _now_s = datetime.datetime.now(datetime.timezone.utc).isoformat()
                            cursor.execute(f'UPDATE users SET is_suspended = {PH}, suspended_until = {PH}, suspension_reason = {PH} WHERE id = {PH}',
                                           (False, None, None, request.user_id))
                            cursor.execute(f'''
                                INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                            ''', (request.user_id, 'account_restored', 'Account Restored! ✅',
                                  'Your suspension period has ended. You can now accept tasks again.',
                                  'unread', _json_acc.dumps({'type': 'system'}), _now_s))
                        except Exception:
                            pass
                except Exception:
                    pass

            # ── 5. Wallet debt check ─────────────────────────────────────────
            if float(u.get('wallet_balance', 0)) < 0:
                return jsonify({'success': False, 'message': 'Your wallet balance is negative. Add money to bring it back to ₹0 to restore task acceptance.'}), 403

            # ── 6. Fetch task (must be active) ───────────────────────────────
            cursor.execute(f'SELECT * FROM tasks WHERE id = {PH} AND status = {PH}', (task_id, 'active'))
            task_row = cursor.fetchone()
            if not task_row:
                return jsonify({'success': False, 'message': 'Task not found or already taken'}), 404
            task = dict_from_row(task_row)

            if task['posted_by'] == request.user_id:
                return jsonify({'success': False, 'message': 'Cannot accept your own task'}), 400

            # ── 6b. Enforce Partner Vehicle & Per-Skill Verification ─────────
            from partner_marketplace import partner_can_accept_category
            can_accept, gate_msg, gate_code = partner_can_accept_category(
                cursor,
                str(request.user_id),
                task.get('category') or 'other',
                task.get('title') or '',
                task.get('description') or '',
            )
            if not can_accept:
                return jsonify({
                    'success': False,
                    'message': gate_msg,
                    'verificationRequired': gate_code,
                }), 403

            if task.get('order_type') == 'store_delivery':
                cursor.execute(
                    f'SELECT status, store_id, id FROM store_orders WHERE task_id = {PH}',
                    (task_id,),
                )
                so_row = cursor.fetchone()
                so_dict = dict_from_row(so_row) if so_row else {}
                if not so_row or so_dict.get('status') not in ('accepted_packing', 'packed'):
                    return jsonify({
                        'success': False,
                        'message': 'This store order is awaiting store confirmation.',
                    }), 409

            # ── 6b. Freelancer tasks require Apply -> Poster Review ───────────
            _acc_cat = str(task.get('category') or '').strip().lower()
            if _is_freelancer_apply_category(_acc_cat):
                return jsonify({
                    'success': False,
                    'message': 'Freelancer projects require applying first. Please submit an application with your portfolio.',
                    'requiresApplication': True,
                }), 400

            # ── 7. One-task-at-a-time check ──────────────────────────────────
            cursor.execute(f'SELECT id, title FROM tasks WHERE accepted_by = {PH} AND status = {PH}', (request.user_id, 'accepted'))
            existing_task = cursor.fetchone()
            if existing_task:
                existing_task = dict_from_row(existing_task)
                return jsonify({
                    'success': False,
                    'message': 'You already have an active task in progress. Complete or release your current task before accepting a new one.',
                    'hasActiveTask': True,
                    'activeTaskId': existing_task['id'],
                    'activeTaskTitle': existing_task['title']
                }), 409

            # ── 8. Accept + notify (all in same transaction) ─────────────────
            helper_name = u.get('name') or 'Someone'
            accepted_at = datetime.datetime.now(datetime.timezone.utc).isoformat()
            _acc_cat = str(task.get('category') or '').strip().lower()
            _is_delivery_transport = (
                _acc_cat in ('delivery', 'transport', 'moving', 'pickup')
                and task.get('order_type') != 'store_delivery'
            )
            if _is_delivery_transport:
                import random as _rand_otp
                _deliv_otp = str(_rand_otp.randint(1000, 9999))
                cursor.execute(f'''
                    UPDATE tasks
                    SET status = 'accepted',
                        accepted_by = {PH},
                        partner_id = {PH},
                        accepted_at = {PH},
                        delivery_otp = COALESCE(NULLIF(delivery_otp, ''), {PH})
                    WHERE id = {PH}
                ''', (request.user_id, request.user_id, accepted_at, _deliv_otp, task_id))
            else:
                cursor.execute(f'''
                    UPDATE tasks SET status = 'accepted', accepted_by = {PH}, partner_id = {PH}, accepted_at = {PH}
                    WHERE id = {PH}
                ''', (request.user_id, request.user_id, accepted_at, task_id))
            if task.get('order_type') == 'store_delivery':
                cursor.execute(
                    f'UPDATE task_escrow SET partner_id = {PH}, updated_at = {PH} WHERE task_id = {PH}',
                    (str(request.user_id), accepted_at, task_id),
                )

            # Generate Stage-1 Shoot Completion OTP when 2-stage Photography task (>= ₹2,000) is accepted
            if _is_photography_category(task.get('category')) and (
                bool(task.get('is_two_stage_escrow')) or float(task.get('price') or 0) >= 2000.0
            ):
                import secrets as _sec_photo
                _s1_otp = f"{_sec_photo.randbelow(9000) + 1000}"
                cursor.execute(
                    f'''
                    UPDATE tasks
                    SET is_two_stage_escrow = {PH},
                        escrow_stage = COALESCE(escrow_stage, {PH}),
                        stage1_otp = COALESCE(stage1_otp, {PH})
                    WHERE id = {PH}
                    ''',
                    (True if PH == '%s' else 1, 'pending', _s1_otp, task_id),
                )

            # Remove broadcast/posted task notifications so they disappear from helpers' screens upon acceptance
            try:
                cursor.execute(f'''
                    DELETE FROM notifications
                    WHERE task_id = {PH}
                      AND notification_type IN ('task_matched', 'matched_task', 'skill_matched', 'nearby_task', 'task_posted', 'new_task')
                ''', (task_id,))
            except Exception:
                pass

            poster_id = task['posted_by']
            action_data = _json_acc.dumps({'type': 'task', 'label': '👁️ View Task', 'taskId': task_id})

            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (poster_id, task_id, 'task_accepted', 'Task Accepted! 🎉',
                  f'{helper_name} has accepted your task "{task["title"]}". Budget: ₹{task["price"]}',
                  'unread', action_data, accepted_at))

            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (request.user_id, task_id, 'task_assigned', 'Task Assigned! 📌',
                  f'You accepted "{task["title"]}". Budget: ₹{task["price"]}. Complete it before the poster cancels!',
                  'unread', action_data, accepted_at))

        # ── 9. Email (non-critical, outside DB block) ─────────────────────────
        try:
            notify_task_accepted_email(poster_id, helper_name, task['title'])
        except Exception:
            pass

        # Push notification to poster
        try:
            send_push_to_user(
                poster_id,
                'Task Accepted! 🎉',
                f'{helper_name} accepted "{task["title"]}". Budget: ₹{task["price"]}',
                '/posted.html'
            )
        except Exception:
            pass

        # FCM push to poster (Android/iOS)
        try:
            if task.get('order_type') == 'store_delivery':
                p_title = 'Delivery Partner Assigned! 🛵'
                p_body = f'{helper_name} has accepted your store delivery "{task["title"]}".'
            else:
                p_title = 'Task Accepted! 🎉'
                p_body = f'{helper_name} accepted your task "{task["title"]}". Budget: ₹{task["price"]}'
            send_fcm_to_user(
                poster_id,
                p_title,
                p_body,
                data={'type': 'task_accepted', 'task_id': str(task_id)},
                channel='workmate4u_main',
                app_type='poster',
            )
            if task.get('order_type') == 'store_delivery':
                socketio.emit('store_order_updated', {
                    'taskId': task_id,
                    'status': 'delivery_partner_assigned',
                    'deliveryPartnerName': helper_name,
                }, room=f'task_{task_id}')
                if task.get('store_id'):
                    socketio.emit('store_order_updated', {
                        'taskId': task_id,
                        'status': 'delivery_partner_assigned',
                        'deliveryPartnerName': helper_name,
                    }, room=f'store_{task.get("store_id")}')
        except Exception:
            pass

        # FCM push to helper confirming assignment
        try:
            send_fcm_to_user(
                request.user_id,
                'Task Assigned! 📌',
                f'You accepted "{task["title"]}". Complete it to earn ₹{task["price"]}.',
                data={'type': 'task_assigned', 'task_id': str(task_id)},
                channel='workmate4u_main',
                app_type='partner',
            )
        except Exception:
            pass

        # Clear in-memory deduplication set for this task so it can re-trigger if later released
        try:
            with _notified_events_lock:
                _notified_task_events = {k for k in _notified_task_events if k[0] != int(task_id)}
        except Exception:
            pass

        # Broadcast task_taken so helpers watching the 10s offer popup see "You missed it"
        try:
            socketio.emit('task_taken', {
                'task_id': str(task_id),
                'taskId': str(task_id),
                'accepted_by': str(request.user_id),
                'title': str(task.get('title') or ''),
            })

            def _notify_helpers_task_taken(_tid, _acc_uid, _poster_uid):
                try:
                    with get_db() as (_tc, _):
                        _tc.execute(f'''
                            SELECT DISTINCT user_id FROM notifications
                            WHERE task_id = {PH}
                              AND notification_type IN ('skill_matched', 'nearby_task')
                              AND user_id != {PH}
                              AND user_id != {PH}
                        ''', (_tid, _acc_uid, _poster_uid))
                        _other_uids = [r[0] for r in _tc.fetchall()]
                    for _ouid in _other_uids:
                        try:
                            send_fcm_to_user(
                                _ouid,
                                'Task Taken',
                                'You missed this task — someone already accepted it.',
                                data={
                                    'type': 'task_taken',
                                    'task_id': str(_tid),
                                    'accepted_by': str(_acc_uid),
                                },
                                channel='workmate4u_main',
                                app_type='partner',
                            )
                        except Exception:
                            pass
                except Exception:
                    pass

            import threading as _taken_thread
            _taken_thread.Thread(
                target=_notify_helpers_task_taken,
                args=(task_id, request.user_id, poster_id),
                daemon=True,
            ).start()
        except Exception:
            pass

        return jsonify({
            'success': True,
            'message': 'Task accepted successfully'
        })
    except Exception as e:
        print(f"❌ Error in accept_task: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Error accepting task: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/abandon', methods=['POST'])
@require_auth
def abandon_task(task_id):
    """Abandon an accepted task - reverts it to active, charges a 10% release
    penalty to the helper's wallet (can push wallet negative -> debt suspension),
    and records the release (auto-suspends for 48h if daily limit exceeded)."""
    try:
        release_penalty = 0.0
        helper_new_balance = None

        with get_db() as (cursor, conn):
            # Check task exists and is accepted by the current user
            cursor.execute(f'SELECT * FROM tasks WHERE id = {PH} AND accepted_by = {PH} AND status = {PH}', (task_id, request.user_id, 'accepted'))
            task = cursor.fetchone()

            if not task:
                return jsonify({'success': False, 'message': 'Task not found or not accepted by you'}), 404

            task_dict = dict_from_row(task)
            try:
                task_price = float(task_dict.get('price') or 0)
                task_service = float(task_dict.get('service_charge') or 0)
            except (TypeError, ValueError):
                task_price = 0.0
                task_service = 0.0
            total_task_value = task_price + task_service

            # Revert task to active
            cursor.execute(f'''
                UPDATE tasks SET status = 'active', accepted_by = NULL, accepted_at = NULL
                WHERE id = {PH}
            ''', (task_id,))

            # ===== 10% release penalty to helper wallet =====
            # Helper releases mid-flight => 10% of total task value is deducted
            # from helper wallet. This is allowed to push the wallet negative;
            # debt suspension (any negative balance) will then block further
            # actions until the helper tops up.
            release_penalty = round(total_task_value * 0.10, 2)
            if release_penalty > 0:
                helper_wallet = get_or_create_wallet(request.user_id, wallet_role='partner')
                helper_balance = float(helper_wallet.get('balance', 0) or 0)
                helper_new_balance = helper_balance - release_penalty
                penalty_now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                cursor.execute(f'''
                    UPDATE wallets
                    SET balance = {PH}, total_spent = total_spent + {PH}, updated_at = {PH}
                    WHERE id = {PH}
                ''', (helper_new_balance, release_penalty, penalty_now, helper_wallet.get('id')))
                cursor.execute(f'''
                    INSERT INTO wallet_transactions (
                        wallet_id, user_id, type, amount, balance_after,
                        description, reference_id, task_id, created_at
                    ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (
                    helper_wallet.get('id'), request.user_id, 'penalty',
                    release_penalty, helper_new_balance,
                    f'Release penalty (10% of \u20b9{total_task_value:.2f} task)',
                    f'release-penalty-{task_id}', task_id, penalty_now
                ))
                print(f"\u26a0\ufe0f Helper {request.user_id} released task {task_id}. Penalty \u20b9{release_penalty:.2f} -> new balance \u20b9{helper_new_balance:.2f}")
                
                # Send FCM notification to helper about penalty deduction
                try:
                    send_fcm_to_user(
                        request.user_id,
                        '⚠️ Release Penalty Deducted',
                        f'₹{release_penalty:.2f} penalty deducted from your wallet for releasing the task.',
                        data={'type': 'penalty_deducted', 'amount': str(release_penalty), 'taskId': str(task_id)},
                        channel='workmate4u_payment',
                        app_type='partner',
                    )
                except Exception as fcm_err:
                    print(f"⚠️ Failed to send penalty FCM notification: {fcm_err}")

        # Ensure suspension columns exist before using them
        _ensure_suspension_columns()

        # Record release and check daily limit
        today = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%d')
        suspended = False
        suspended_until_iso = None
        daily_count = 0

        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT daily_releases, daily_release_date FROM users WHERE id = {PH}', (request.user_id,))
            row = cursor.fetchone()
            if row:
                row_dict = dict_from_row(row) if not isinstance(row, dict) else row
                current_count = int(row_dict.get('daily_releases', 0) or 0)
                release_date = row_dict.get('daily_release_date', '')
                if release_date != today:
                    current_count = 0
                daily_count = current_count + 1

                if daily_count > 3:
                    until = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=48)
                    suspended_until_iso = until.isoformat()
                    cursor.execute(f'''
                        UPDATE users SET daily_releases = {PH}, daily_release_date = {PH},
                            suspended_until = {PH}, is_suspended = {PH}, suspension_reason = {PH},
                            suspended_at = {PH}
                        WHERE id = {PH}
                    ''', (daily_count, today, suspended_until_iso, True, 'Too many task releases',
                          datetime.datetime.now(datetime.timezone.utc).isoformat(), request.user_id))
                    suspended = True
                    print(f"⚠️ User {request.user_id} suspended until {suspended_until_iso} (released {daily_count} tasks today)")
                    
                    # Notify helper about suspension
                    import json as _json
                    sus_now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                    cursor.execute(f'''
                        INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                        VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                    ''', (request.user_id, 'account_suspended',
                          'Account Suspended ⛔',
                          f'You released {daily_count} tasks today. Your account is suspended for 48 hours until {datetime.datetime.fromisoformat(suspended_until_iso).strftime("%b %d, %I:%M %p")} UTC.',
                          'unread', _json.dumps({'type': 'system', 'suspendedUntil': suspended_until_iso}), sus_now))
                else:
                    cursor.execute(f'''
                        UPDATE users SET daily_releases = {PH}, daily_release_date = {PH}
                        WHERE id = {PH}
                    ''', (daily_count, today, request.user_id))

        # Notify poster that helper released their task and re-broadcast task notification with updated time
        try:
            with get_db() as (cursor, conn):
                cursor.execute(f'SELECT title, posted_by, price FROM tasks WHERE id = {PH}', (task_id,))
                t = cursor.fetchone()
                if t:
                    t = dict_from_row(t)
                    cursor.execute(f'SELECT name FROM users WHERE id = {PH}', (request.user_id,))
                    h = cursor.fetchone()
                    h_name = (dict_from_row(h) if h else {}).get('name', 'The helper')
                    import json
                    notif_data = json.dumps({'type': 'task', 'label': '👁️ View Task', 'taskId': task_id})
                    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                    cursor.execute(f'''
                        INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                        VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                    ''', (t['posted_by'], task_id, 'task_released',
                          'Task Released ⚠️',
                          f'{h_name} has released your task "{t["title"]}". It is now available for other helpers to accept.',
                          'unread', notif_data, now))

                    # Send push notification + FCM to poster about the release details
                    try:
                        send_fcm_to_user(
                            t['posted_by'],
                            'Task Released ⚠️',
                            f'{h_name} has released your task "{t["title"]}". It is now available for other helpers to accept.',
                            data={'type': 'task_released', 'taskId': str(task_id)},
                            channel='workmate4u_main',
                            app_type='poster',
                        )
                    except Exception:
                        pass

                    # Clear in-memory deduplication cache for this task so it can notify again
                    try:
                        with _notified_events_lock:
                            _notified_task_events = {k for k in _notified_task_events if k[0] != int(task_id)}
                    except Exception:
                        pass

                    # Re-trigger skill matched and nearby notifications in a daemon thread with the updated timestamp
                    import threading as _notify_thread
                    _rel_task_id = task_id
                    _rel_poster_id = t['posted_by']
                    _notify_thread.Thread(
                        target=lambda: (
                            _do_notify_skill_matched(_rel_task_id, _rel_poster_id),
                            _do_notify_nearby(_rel_task_id, _rel_poster_id),
                        ),
                        daemon=True,
                    ).start()
        except Exception as notif_err:
            print(f"⚠️ Failed to create release notification: {notif_err}")
        
        print(f"✅ Task {task_id} abandoned by user {request.user_id} — release #{daily_count} today")
        debt_suspended = (helper_new_balance is not None and helper_new_balance < 0)
        return jsonify({
            'success': True,
            'message': (
                f'Task released. \u20b9{release_penalty:.2f} (10%) was deducted as a release penalty.'
                if release_penalty > 0 else 'Task released. It is now available for others.'
            ),
            'dailyReleaseCount': daily_count,
            'suspended': suspended,
            'suspendedUntil': suspended_until_iso,
            'releasePenalty': release_penalty,
            'newBalance': helper_new_balance,
            'debtSuspended': debt_suspended,
            'debtAmount': abs(helper_new_balance) if (helper_new_balance is not None and helper_new_balance < 0) else 0
        })
    except Exception as e:
        print(f"❌ Error in abandon_task: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Error abandoning task: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/poster-cancel', methods=['POST'])
@require_auth
def poster_cancel_accepted_task(task_id):
    """Poster cancels an accepted task (e.g., helper unresponsive). The task
    is permanently deleted from the database — it will not be visible to any
    user (poster, helper, browse, admin). The previously assigned helper is
    notified. No financial penalty and no suspension."""
    try:
        body = request.get_json(silent=True) or {}
        reason = (body.get('reason') or '').strip()[:300]

        helper_id = None
        task_title = None

        with get_db() as (cursor, conn):
            cursor.execute(
                f'SELECT id, posted_by, accepted_by, status, title FROM tasks WHERE id = {PH}',
                (task_id,)
            )
            task = cursor.fetchone()
            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            task = dict_from_row(task)

            if task['posted_by'] != request.user_id:
                return jsonify({'success': False, 'message': 'Only the task poster can cancel this acceptance'}), 403
            if task['status'] != 'accepted':
                return jsonify({
                    'success': False,
                    'message': f"Cannot cancel task with status '{task['status']}'. Only accepted tasks can be cancelled."
                }), 400

            helper_id = task['accepted_by']
            task_title = task['title']

            # Permanently delete task and clean up FK references
            # NOTE: helper + poster DB notifications are inserted AFTER this cleanup.
            _safe_delete_tasks(cursor, task_id)

            cursor.execute(f'DELETE FROM tasks WHERE id = {PH}', (task_id,))

            # Store cancellation confirmation in DB for the poster
            # Must be done AFTER the task_id cleanup so it isn't deleted.
            # No task_id on this record so it persists permanently.
            try:
                cursor.execute('SAVEPOINT sp_poster_notif')
                import json as _json_cancel
                _now_cancel = datetime.datetime.now(datetime.timezone.utc).isoformat()
                _poster_db_msg = f'Your task "{task_title}" has been cancelled and removed.'
                if reason:
                    _poster_db_msg += f' Reason: {reason}'
                cursor.execute(f'''
                    INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (request.user_id, 'task_cancelled_confirmation',
                      'Task Cancelled ✅', _poster_db_msg,
                      'unread', _json_cancel.dumps({'type': 'task_cancelled_confirmation'}), _now_cancel))
                cursor.execute('RELEASE SAVEPOINT sp_poster_notif')
            except Exception as _pn_err:
                print(f"⚠️ Failed to create poster cancel DB notification: {_pn_err}")
                try: cursor.execute('ROLLBACK TO SAVEPOINT sp_poster_notif')
                except Exception: pass

            # Store cancellation notification for the helper too.
            # Done AFTER task deletion + cleanup, WITHOUT task_id, so it is never
            # deleted by the "DELETE FROM notifications WHERE task_id=X" cleanup.
            if helper_id:
                try:
                    cursor.execute('SAVEPOINT sp_helper_notif')
                    import json as _json_helper
                    _now_helper = datetime.datetime.now(datetime.timezone.utc).isoformat()
                    _helper_msg = f'The poster has cancelled task "{task_title}" and removed it.'
                    if reason:
                        _helper_msg += f' Reason: {reason}'
                    cursor.execute(f'''
                        INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                        VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                    ''', (helper_id, 'task_cancelled_by_poster',
                          'Task Cancelled by Poster ⚠️', _helper_msg,
                          'unread', _json_helper.dumps({'type': 'task_cancelled_by_poster'}), _now_helper))
                    cursor.execute('RELEASE SAVEPOINT sp_helper_notif')
                except Exception as _hn_err:
                    print(f"⚠️ Failed to create helper cancel DB notification: {_hn_err}")
                    try: cursor.execute('ROLLBACK TO SAVEPOINT sp_helper_notif')
                    except Exception: pass

        print(f"✅ Poster {request.user_id} cancelled & deleted task {task_id} (helper {helper_id})")

        # Async FCM pushes so cancel responds immediately
        if helper_id:
            _cancel_msg = f'The poster cancelled task "{task_title}".'
            if reason:
                _cancel_msg += f' Reason: {reason}'
            _run_async_bg(
                send_fcm_to_user,
                helper_id,
                'Task Cancelled ⚠️',
                _cancel_msg,
                data={'type': 'task_cancelled_by_poster', 'task_id': str(task_id)},
                channel='workmate4u_main',
                app_type='partner',
            )

        _poster_cancel_msg = f'Your task "{task_title}" has been cancelled and removed.'
        if reason:
            _poster_cancel_msg += f' Reason: {reason}'
        _run_async_bg(
            send_fcm_to_user,
            request.user_id,
            'Task Cancelled ✅',
            _poster_cancel_msg,
            data={'type': 'task_cancelled_confirmation', 'task_id': str(task_id)},
            channel='workmate4u_main',
            app_type='poster',
        )

        return jsonify({
            'success': True,
            'message': 'Task cancelled and removed.',
            'deleted': True
        })
    except Exception as e:
        print(f"❌ Error in poster_cancel_accepted_task: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Error cancelling task: {str(e)}'}), 500


def _iso(v):
    """Serialize a date/datetime value to UTC ISO-8601 string safely."""
    if v is None:
        return None
    if hasattr(v, 'isoformat'):
        if getattr(v, 'tzinfo', None) is None:
            v = v.replace(tzinfo=datetime.timezone.utc)
        return v.isoformat()
    return str(v)


def _fetch_store_order_dict(cursor, conn, task_id, task_row, user_id):
    """Fetch serialized store_order dict (including pickup_otp for assigned delivery partner)."""
    import datetime as _dt

    def _iso(v):
        if v is None:
            return None
        if hasattr(v, 'isoformat'):
            if getattr(v, 'tzinfo', None) is None:
                v = v.replace(tzinfo=_dt.timezone.utc)
            return v.isoformat()
        return str(v)

    if not task_row:
        return None
    try:
        from partner_marketplace import ensure_store_order_milestone_cols, generate_unique_pickup_otp
        ensure_store_order_milestone_cols(cursor, conn)
        cursor.execute(f'''
            SELECT so.*, ps.store_name, ps.address AS store_address,
                   ps.lat AS store_lat, ps.lng AS store_lng,
                   ps.owner_partner_id, su.phone AS store_phone
            FROM store_orders so
            LEFT JOIN partner_stores ps ON ps.id = so.store_id
            LEFT JOIN users su ON su.id = ps.owner_partner_id
            WHERE so.task_id = {PH}
            ORDER BY COALESCE(so.stop_sequence, 1) ASC, so.id ASC
        ''', (task_id,))
        all_rows = [dict_from_row(r) for r in cursor.fetchall()]
        if not all_rows:
            return None
        t_d = dict_from_row(task_row) if not isinstance(task_row, dict) else task_row
        is_assigned_delivery = str(t_d.get('accepted_by') or '') == str(user_id)
        stops = []
        for so_d in all_rows:
            pickup_otp_val = str(so_d.get('pickup_otp') or '').strip()
            if is_assigned_delivery and not pickup_otp_val and so_d.get('id'):
                pickup_otp_val = generate_unique_pickup_otp(cursor)
                try:
                    cursor.execute(
                        f"UPDATE store_orders SET pickup_otp = {PH} WHERE id = {PH} AND (pickup_otp IS NULL OR pickup_otp = '')",
                        (pickup_otp_val, so_d.get('id')),
                    )
                    conn.commit()
                except Exception:
                    pass
            stops.append({
                'id': so_d.get('id'),
                'store_id': so_d.get('store_id'),
                'store_name': so_d.get('store_name'),
                'store_address': so_d.get('store_address'),
                'store_phone': so_d.get('store_phone') or '',
                'stop_sequence': int(so_d.get('stop_sequence') or 1),
                'lat': float(so_d.get('store_lat')) if so_d.get('store_lat') is not None else None,
                'lng': float(so_d.get('store_lng')) if so_d.get('store_lng') is not None else None,
                'status': so_d.get('status'),
                'items_total': float(so_d.get('items_total') or 0),
                'items_json': so_d.get('items_json'),
                'accepted_at': _iso(so_d.get('accepted_at')),
                'packed_at': _iso(so_d.get('packed_at')),
                'reached_store_at': _iso(so_d.get('reached_store_at')),
                'otp_verified_at': _iso(so_d.get('otp_verified_at')),
                'picked_up_at': _iso(so_d.get('picked_up_at')),
                'reached_delivery_at': _iso(so_d.get('reached_delivery_at') or t_d.get('reached_delivery_at')),
                'delivery_otp_verified_at': _iso(so_d.get('delivery_otp_verified_at') or t_d.get('delivery_otp_verified_at')),
                'offer_expires_at': _iso(so_d.get('offer_expires_at')),
                'pickup_otp': pickup_otp_val if is_assigned_delivery else None,
            })
        primary = dict(stops[0])
        primary['store_orders'] = stops
        return primary
    except Exception as _so_err:
        print(f"[store_order lookup task={task_id}] error: {_so_err}")
        return None


@app.route('/api/tasks/<int:task_id>', methods=['GET'])
@require_auth
def get_task(task_id):
    """Get a single task by ID — used when tapping a task_matched FCM notification."""
    import datetime as _dt
    _ensure_verify_columns()
    _ensure_photography_escrow_columns()

    def _iso(v):
        if v is None:
            return None
        if hasattr(v, 'isoformat'):
            if getattr(v, 'tzinfo', None) is None:
                v = v.replace(tzinfo=_dt.timezone.utc)
            return v.isoformat()
        return str(v)

    try:
        with get_db() as (cursor, conn):
            # Use t.* so we never fail on optional columns that may not exist
            # yet (e.g. helper_final_completed_at, drop_location_*). We then
            # access them via .get() which returns None for absent keys.
            cursor.execute(f'''
                SELECT t.*,
                       COALESCE(u.name, 'Anonymous') AS poster_name,
                       COALESCE(u.rating, 5.0)       AS poster_rating,
                       u.phone                        AS poster_phone,
                       h.name                         AS helper_name,
                       h.phone                        AS helper_phone,
                       COALESCE(h.rating, 5.0)        AS helper_rating
                FROM tasks t
                LEFT JOIN users u ON u.id = t.posted_by
                LEFT JOIN users h ON h.id = t.accepted_by
                WHERE t.id = {PH}
                  AND t.status NOT IN ('removed', 'flagged', 'suspicious')
            ''', (task_id,))
            row = cursor.fetchone()
            store_order_dict = _fetch_store_order_dict(cursor, conn, task_id, row, request.user_id)
        if not row:
            return jsonify({'success': False, 'message': 'Task not found'}), 404
        task = dict_from_row(row)
        with get_db() as (_mc, _):
            _app_meta = _get_applicants_meta(_mc, [task['id']], request.user_id)
        show_poster_phone = (str(task.get('accepted_by') or '') == str(request.user_id))
        show_helper_phone = (str(task.get('posted_by') or '') == str(request.user_id))
        completed_at = task.get('completed_at') or task.get('helper_final_completed_at')
        return jsonify({
            'success': True,
            'task': {
                'id': task['id'],
                'title': task.get('title', ''),
                'description': task.get('description', ''),
                'category': task.get('category', ''),
                'location': {
                    'lat': task.get('location_lat'),
                    'lng': task.get('location_lng'),
                    'address': task.get('location_address', '')
                },
                'drop_location': {
                    'lat': task.get('drop_location_lat'),
                    'lng': task.get('drop_location_lng'),
                    'address': task.get('drop_location_address') or ''
                } if (task.get('drop_location_lat') or task.get('drop_location_address')) else None,
                'drop_location_lat': float(task['drop_location_lat']) if task.get('drop_location_lat') is not None else None,
                'drop_location_lng': float(task['drop_location_lng']) if task.get('drop_location_lng') is not None else None,
                'pickup_address': task.get('location_address') or '',
                'drop_address': task.get('drop_location_address') or '',
                'drop_location_address': task.get('drop_location_address') or '',
                'price': normalize_repair_visit_price(task.get('category'), task.get('price') or 0),
                'service_charge': float(task.get('service_charge') or 0),
                'postedBy': {
                    'id': task.get('posted_by'),
                    'name': task.get('poster_name', 'Anonymous'),
                    'rating': float(task.get('poster_rating') or 5.0),
                    'tasksPosted': int(task.get('tasks_posted') or 0),
                    'phone': task.get('poster_phone') or '' if show_poster_phone else ''
                },
                'posted_by': task.get('posted_by'),
                'poster_name': task.get('poster_name', 'Anonymous'),
                'helper_name': task.get('helper_name') or '',
                'poster_phone': task.get('poster_phone') or '' if show_poster_phone else '',
                'helper_phone': task.get('helper_phone') or '' if show_helper_phone else '',
                'accepted_by': task.get('accepted_by'),
                'is_paid': task.get('is_paid', False),
                'status': task.get('status', 'active'),
                'completion_proof': task.get('completion_proof'),
                'deliverable_file_name': task.get('deliverable_file_name'),
                'deliverable_url': task.get('deliverable_url'),
                'deliverable_note': task.get('deliverable_note'),
                'revision_note': task.get('revision_note'),
                'revision_count': int(task.get('revision_count') or 0),
                'max_revisions': int(task.get('max_revisions') or 5),
                'applicants_count': _app_meta.get(str(task['id']), (0, False))[0],
                'has_applied': _app_meta.get(str(task['id']), (0, False))[1],
                'reached_store_at': _iso(task.get('reached_store_at')) or (store_order_dict.get('reached_store_at') if store_order_dict else None),
                'order_type': task.get('order_type') or ('store_delivery' if store_order_dict else None),
                'is_prepaid': bool(task.get('is_prepaid')),
                'store_id': task.get('store_id'),
                'store_order_id': store_order_dict.get('id') if store_order_dict else None,
                'store_order': store_order_dict,
                'store_orders': store_order_dict.get('store_orders') if store_order_dict else None,
                'extra_stop_fee': float(task.get('extra_stop_fee') or 0),
                'reached_delivery_at': _iso(task.get('reached_delivery_at')) or (store_order_dict.get('reached_delivery_at') if store_order_dict else None),
                'has_delivery_otp': bool(str(task.get('delivery_otp') or '').strip()),
                'delivery_otp': str(task.get('delivery_otp') or '').strip() if show_helper_phone else None,
                'delivery_otp_verified_at': _iso(task.get('delivery_otp_verified_at')) or (store_order_dict.get('delivery_otp_verified_at') if store_order_dict else None),
                'is_two_stage_escrow': bool(task.get('is_two_stage_escrow')) or (_is_photography_category(task.get('category')) and float(task.get('price') or 0) >= 2000.0),
                'escrow_stage': task.get('escrow_stage') or ('pending' if (_is_photography_category(task.get('category')) and float(task.get('price') or 0) >= 2000.0) else None),
                'stage1_otp': str(task.get('stage1_otp') or '').strip() if (show_helper_phone and task.get('stage1_otp')) else None,
                'stage1_released_at': _iso(task.get('stage1_released_at')),
                'stage1_released_amount': float(task.get('stage1_released_amount')) if task.get('stage1_released_amount') is not None else None,
                'stage1_partner_net': float(task.get('stage1_partner_net')) if task.get('stage1_partner_net') is not None else None,
                'stage2_partner_net': float(task.get('stage2_partner_net')) if task.get('stage2_partner_net') is not None else None,
                'gallery_link': task.get('gallery_link'),
                'gallery_submitted_at': _iso(task.get('gallery_submitted_at')),
                'care_details': _parse_care_json(task.get('care_details')),
                'emergency_contact': task.get('emergency_contact'),
                'care_logs': _parse_care_json(task.get('care_logs'), []),
                'has_job_done_otp': bool(str(task.get('job_done_otp') or '').strip()),
                'job_done_otp': str(task.get('job_done_otp') or '').strip() if show_poster_phone else None,
                'job_done_at': _iso(task.get('job_done_at')),
                'job_otp_verified_at': _iso(task.get('job_otp_verified_at')),
                'service_reached_at': _iso(task.get('service_reached_at')),
                'postedAt': _iso(task.get('posted_at')),
                'expiresAt': _iso(task.get('expires_at')),
                'accepted_at': _iso(task.get('accepted_at')),
                'completed_at': _iso(completed_at),
            }
        })
    except Exception as e:
        print(f"[GET /api/tasks/{task_id}] Error: {e}")
        import traceback; traceback.print_exc()
        return jsonify({'success': False, 'message': 'Failed to load task.'}), 500


@app.route('/api/tasks/<int:task_id>/care-log', methods=['POST'])
@require_auth
def add_care_task_log(task_id):
    """Append a timestamped Care Services milestone update and notify the poster."""
    try:
        _ensure_care_service_columns()
        data = request.get_json() or {}
        label = str(data.get('label') or '').strip()[:80]
        note = str(data.get('note') or '').strip()[:240]
        if not label:
            return jsonify({'success': False, 'message': 'Milestone label is required.'}), 400

        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
            task = cursor.fetchone()
            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            task = dict(task)
            if request.user_id not in (task.get('posted_by'), task.get('accepted_by')):
                return jsonify({'success': False, 'message': 'Not authorized for this task.'}), 403

            import datetime, json as _cj
            now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()
            logs = _parse_care_json(task.get('care_logs'), [])
            if not isinstance(logs, list):
                logs = []
            entry = {
                'label': label,
                'note': note,
                'at': now_iso,
                'by': request.user_id,
            }
            logs.append(entry)
            cursor.execute(
                f'UPDATE tasks SET care_logs = {PH} WHERE id = {PH}',
                (_cj.dumps(logs), task_id),
            )
            target_uid = task.get('posted_by') if request.user_id == task.get('accepted_by') else task.get('accepted_by')
            if target_uid:
                cursor.execute(
                    f'''INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, created_at)
                        VALUES ({PH}, {PH}, 'care_log', {PH}, {PH}, 'unread', {PH})''',
                    (
                        target_uid,
                        task_id,
                        f'Care Update: {label}',
                        note or f'{label} logged for "{task.get("title") or "Care Task"}".',
                        now_iso,
                    ),
                )
            conn.commit()

        try:
            socketio.emit('task_updated', {'task_id': task_id, 'care_logs': logs})
        except Exception:
            pass
        return jsonify({'success': True, 'care_logs': logs}), 200
    except Exception as e:
        print(f'[POST /api/tasks/{task_id}/care-log] Error: {e}')
        return jsonify({'success': False, 'message': 'Failed to save care update.'}), 500


@app.route('/api/tasks/<int:task_id>/care-sos', methods=['POST'])
@require_auth
def trigger_care_sos(task_id):
    """Trigger a high-priority Care Services SOS alert for the task participants."""
    try:
        _ensure_care_service_columns()
        data = request.get_json() or {}
        reason = str(data.get('reason') or 'Emergency assistance requested').strip()[:240]
        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
            task = cursor.fetchone()
            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            task = dict(task)
            if request.user_id not in (task.get('posted_by'), task.get('accepted_by')):
                return jsonify({'success': False, 'message': 'Not authorized for this task.'}), 403

            import datetime, json as _cj
            now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()
            logs = _parse_care_json(task.get('care_logs'), [])
            if not isinstance(logs, list):
                logs = []
            logs.append({'label': 'SOS Alert Triggered', 'note': reason, 'at': now_iso, 'by': request.user_id})
            cursor.execute(f'UPDATE tasks SET care_logs = {PH} WHERE id = {PH}', (_cj.dumps(logs), task_id))
            other_uid = task.get('posted_by') if request.user_id == task.get('accepted_by') else task.get('accepted_by')
            if other_uid:
                cursor.execute(
                    f'''INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, created_at)
                        VALUES ({PH}, {PH}, 'care_sos', 'Care SOS Alert', {PH}, 'unread', {PH})''',
                    (other_uid, task_id, reason, now_iso),
                )
            conn.commit()
        return jsonify({
            'success': True,
            'emergency_contact': task.get('emergency_contact'),
            'care_logs': logs,
        }), 200
    except Exception as e:
        print(f'[POST /api/tasks/{task_id}/care-sos] Error: {e}')
        return jsonify({'success': False, 'message': 'Failed to trigger SOS alert.'}), 500


@app.route('/api/tasks/<int:task_id>', methods=['PUT'])
@require_auth
def update_task(task_id):
    """Update a task (only poster can edit, only while active)"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
            task = cursor.fetchone()

            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404

            task = dict_from_row(task)

            if task['posted_by'] != request.user_id:
                return jsonify({'success': False, 'message': 'Only the task poster can edit this task'}), 403

            if task['status'] != 'active':
                return jsonify({'success': False, 'message': 'Only active tasks can be edited'}), 400

            data = request.get_json() or {}

            raw_title = data.get('title')
            title = str(raw_title).strip() if raw_title is not None else str(task.get('title') or '').strip()
            raw_desc = data.get('description')
            description = str(raw_desc).strip() if raw_desc is not None else str(task.get('description') or '').strip()
            raw_cat = data.get('category')
            category = str(raw_cat).strip().lower() if raw_cat is not None else str(task.get('category') or '').strip().lower()
            raw_price = data.get('price', data.get('budget', task.get('price')))

            if not title:
                return jsonify({'success': False, 'message': 'title is required'}), 400
            if not description:
                return jsonify({'success': False, 'message': 'description is required'}), 400
            if not category:
                return jsonify({'success': False, 'message': 'category is required'}), 400
            if raw_price is None:
                return jsonify({'success': False, 'message': 'price is required'}), 400

            if len(title) > 200:
                return jsonify({'success': False, 'message': 'Title max 200 characters'}), 400
            if len(description) > 5000:
                return jsonify({'success': False, 'message': 'Description max 5000 characters'}), 400

            try:
                price = float(raw_price)
                if price <= 0:
                    return jsonify({'success': False, 'message': 'Price must be greater than ₹0'}), 400
            except (ValueError, TypeError):
                return jsonify({'success': False, 'message': 'Invalid price'}), 400

            allowed, reason = screen_task_content(title, description, category)
            if not allowed:
                return jsonify({'success': False, 'message': 'This task violates our content policy. ' + reason, 'policyViolation': True}), 422

            location = data.get('location') or {}
            if not isinstance(location, dict):
                location = {}
            location_lat = location.get('lat') if location.get('lat') is not None else (
                data.get('latitude') if data.get('latitude') is not None else (
                    data.get('location_lat') if data.get('location_lat') is not None else task.get('location_lat')
                )
            )
            location_lng = location.get('lng') if location.get('lng') is not None else (
                data.get('longitude') if data.get('longitude') is not None else (
                    data.get('location_lng') if data.get('location_lng') is not None else task.get('location_lng')
                )
            )
            pickup_addr_val = (
                data.get('pickup_address') or
                data.get('pickupAddress') or
                data.get('pickup_addr') or
                data.get('from_address')
            )
            location_address = pickup_addr_val or location.get('address') or data.get('address') or data.get('location_address') or task.get('location_address') or ''

            drop_location = data.get('dropLocation') or data.get('drop_location') or {}
            if not isinstance(drop_location, dict):
                drop_location = {}
            drop_lat = drop_location.get('lat') if drop_location.get('lat') is not None else task.get('drop_location_lat')
            drop_lng = drop_location.get('lng') if drop_location.get('lng') is not None else task.get('drop_location_lng')
            drop_addr_val = (
                drop_location.get('address') or
                data.get('drop_location_address') or
                data.get('delivery_address') or
                data.get('drop_address') or
                data.get('dropAddress') or
                task.get('drop_location_address')
            )

            client_sc = data.get('serviceCharge', data.get('service_charge'))
            try:
                client_sc_val = float(client_sc) if client_sc is not None else None
            except (TypeError, ValueError):
                client_sc_val = None
            new_service_charge = (
                client_sc_val
                if (client_sc_val is not None and 0 <= client_sc_val <= 500)
                else get_service_charge(category)
            )

            cursor.execute(f'''
                UPDATE tasks
                SET title = {PH}, description = {PH}, category = {PH},
                    location_lat = {PH}, location_lng = {PH}, location_address = {PH},
                    drop_location_lat = {PH}, drop_location_lng = {PH}, drop_location_address = {PH},
                    price = {PH}, service_charge = {PH}
                WHERE id = {PH}
            ''', (title, description, category,
                  location_lat, location_lng, location_address,
                  drop_lat, drop_lng, drop_addr_val,
                  price, new_service_charge, task_id))
            conn.commit()

        try:
            old_price = float(task.get('price') or 0)
            socketio.emit('task_updated', {
                'task_id': task_id,
                'title': title,
                'category': category,
                'price': price,
                'previous_price': old_price,
            })
            if '_notify_task_updated_async' in globals():
                _notify_task_updated_async(task_id, price, old_price)
        except Exception as notify_err:
            print(f"⚠️ task_updated notify error for {task_id}: {notify_err}")

        print(f"✅ Task {task_id} updated by user {request.user_id}")
        return jsonify({'success': True, 'message': 'Task updated successfully'})
    except Exception as e:
        print(f"❌ Error in update_task: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': 'Error updating task. Please try again.'}), 500


@app.route('/api/tasks/<int:task_id>', methods=['DELETE'])
@require_auth
def delete_task(task_id):
    """Delete a task (only poster can delete)"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT posted_by, accepted_by, status, title FROM tasks WHERE id = {PH}', (task_id,))
            task = cursor.fetchone()

            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404

            task = dict_from_row(task)

            if task['posted_by'] != request.user_id:
                return jsonify({'success': False, 'message': 'Only the task poster can delete this task'}), 403

            if task['status'] in ('completed', 'paid'):
                return jsonify({'success': False, 'message': f"Cannot delete task with status '{task['status']}'"}), 400

            task_title = task.get('title', '')
            helper_id = task.get('accepted_by')

            # Clean up all FK references then delete the task
            _safe_delete_tasks(cursor, task_id)
            cursor.execute(f'DELETE FROM tasks WHERE id = {PH}', (task_id,))

            # Store cancellation confirmation in DB for the poster
            try:
                cursor.execute('SAVEPOINT sp_del_notif')
                import json as _json_del
                _now_del = datetime.datetime.now(datetime.timezone.utc).isoformat()
                cursor.execute(f'''
                    INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (request.user_id, 'task_cancelled_confirmation',
                      'Task Cancelled \u2705',
                      f'Your task "{task_title}" has been cancelled and removed.',
                      'unread', _json_del.dumps({'type': 'task_cancelled_confirmation', 'task_id': str(task_id)}), _now_del))

                if helper_id:
                    cursor.execute(f'''
                        INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                        VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                    ''', (helper_id, 'task_cancelled_by_poster',
                          'Task Cancelled by Poster ⚠️',
                          f'The poster has cancelled task "{task_title}" and removed it.',
                          'unread', _json_del.dumps({'type': 'task_cancelled_by_poster', 'task_id': str(task_id)}), _now_del))
                cursor.execute('RELEASE SAVEPOINT sp_del_notif')
            except Exception:
                try: cursor.execute('ROLLBACK TO SAVEPOINT sp_del_notif')
                except Exception: pass

        print(f"✅ Task {task_id} deleted by user {request.user_id}")

        # Async FCM pushes so task deletion responds immediately
        if helper_id:
            _run_async_bg(
                send_fcm_to_user,
                helper_id,
                'Task Cancelled ⚠️',
                f'The poster has cancelled task "{task_title}".',
                data={'type': 'task_cancelled_by_poster', 'task_id': str(task_id)},
                channel='workmate4u_main',
            )

        _run_async_bg(
            send_fcm_to_user,
            request.user_id,
            'Task Cancelled \u2705',
            f'Your task "{task_title}" has been cancelled and removed.',
            data={'type': 'task_cancelled_confirmation', 'task_id': str(task_id)},
            channel='workmate4u_main',
        )

        return jsonify({'success': True, 'message': 'Task deleted successfully'})
    except Exception as e:
        print(f"❌ Error in delete_task: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Error deleting task: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/details', methods=['GET'])
@require_auth
def get_task_details(task_id):
    """Get task details with provider and helper info for Task In Progress page"""
    with get_db() as (cursor, conn):
        # Get task with poster and helper details
        cursor.execute(f'''
            SELECT t.*, 
                   poster.name as provider_name, poster.phone as provider_phone, 
                   poster.rating as provider_rating, poster.tasks_completed as provider_tasks,
                   helper.name as helper_name, helper.phone as helper_phone,
                   helper.rating as helper_rating, helper.tasks_completed as helper_tasks_completed
            FROM tasks t
            LEFT JOIN users poster ON t.posted_by = poster.id
            LEFT JOIN users helper ON t.accepted_by = helper.id
            WHERE t.id = {PH} AND t.status IN ('accepted', 'completed', 'done', 'verify_pending', 'payment_released', 'paid')
        ''', (task_id,))
        task = cursor.fetchone()
        
        if not task:
            return jsonify({'success': False, 'message': 'Task not found'}), 404
        
        task = dict_from_row(task)
        store_order_dict = _fetch_store_order_dict(cursor, conn, task_id, task, request.user_id)
        _app_meta_single = _get_applicants_meta(cursor, [task_id], request.user_id)

        hired_delivery_timeline = ''
        try:
            cursor.execute(f'''
                SELECT delivery_timeline FROM task_applications
                WHERE task_id = {PH} AND status = 'accepted'
                ORDER BY id DESC LIMIT 1
            ''', (task_id,))
            app_row = cursor.fetchone()
            if app_row:
                hired_delivery_timeline = (
                    app_row[0] if isinstance(app_row, (list, tuple))
                    else dict_from_row(app_row).get('delivery_timeline')
                ) or ''
        except Exception:
            hired_delivery_timeline = ''

        # Check who has already rated for this task
        poster_has_rated_helper = False
        helper_has_rated_poster = False
        if task.get('posted_by') and task.get('accepted_by'):
            cursor.execute(f'''
                SELECT rater_id FROM helper_ratings WHERE task_id = {PH} AND rater_id IN ({PH}, {PH})
            ''', (task_id, task['posted_by'], task['accepted_by']))
            raters = {row[0] if isinstance(row, (list, tuple)) else dict_from_row(row).get('rater_id')
                      for row in cursor.fetchall()}
            poster_has_rated_helper = task['posted_by'] in raters
            helper_has_rated_poster = task['accepted_by'] in raters

        return jsonify({
            'success': True,
            'task': {
                'id': task['id'],
                'title': task['title'],
                'description': task['description'],
                'category': task['category'],
                'amount': normalize_repair_visit_price(task['category'], task['price']),
                'price': normalize_repair_visit_price(task['category'], task['price']),
                'service_charge': float(task.get('service_charge', 0)),
                'location': {
                    'lat': task['location_lat'],
                    'lng': task['location_lng'],
                    'address': task['location_address']
                },
                'drop_location': {
                    'lat': task.get('drop_location_lat'),
                    'lng': task.get('drop_location_lng'),
                    'address': task.get('drop_location_address') or ''
                } if (task.get('drop_location_lat') or task.get('drop_location_address')) else None,
                'drop_location_lat': task.get('drop_location_lat'),
                'drop_location_lng': task.get('drop_location_lng'),
                'drop_location_address': task.get('drop_location_address') or '',
                'drop_address': task.get('drop_location_address') or '',
                'pickup_address': task.get('location_address') or '',
                'status': task['status'],
                'completion_proof': task.get('completion_proof'),
                'deliverable_file_name': task.get('deliverable_file_name'),
                'deliverable_url': task.get('deliverable_url'),
                'deliverable_note': task.get('deliverable_note'),
                'revision_note': task.get('revision_note'),
                'revision_count': int(task.get('revision_count') or 0),
                'max_revisions': int(task.get('max_revisions') or 5),
                'applicants_count': _app_meta_single.get(str(task['id']), (0, False))[0],
                'has_applied': _app_meta_single.get(str(task['id']), (0, False))[1],
                'delivery_timeline': hired_delivery_timeline,
                'reached_store_at': _iso(task.get('reached_store_at')) or (store_order_dict.get('reached_store_at') if store_order_dict else None),
                'order_type': task.get('order_type') or ('store_delivery' if store_order_dict else None),
                'is_prepaid': bool(task.get('is_prepaid')),
                'store_id': task.get('store_id'),
                'store_order_id': store_order_dict.get('id') if store_order_dict else None,
                'store_order': store_order_dict,
                'store_orders': store_order_dict.get('store_orders') if store_order_dict else None,
                'extra_stop_fee': float(task.get('extra_stop_fee') or 0),
                'reached_delivery_at': str(task.get('reached_delivery_at')) if task.get('reached_delivery_at') else (store_order_dict.get('reached_delivery_at') if store_order_dict else None),
                'has_delivery_otp': bool(str(task.get('delivery_otp') or '').strip()),
                'delivery_otp': str(task.get('delivery_otp') or '').strip() if str(task.get('posted_by') or '') == str(request.user_id) else None,
                'delivery_otp_verified_at': str(task.get('delivery_otp_verified_at')) if task.get('delivery_otp_verified_at') else (store_order_dict.get('delivery_otp_verified_at') if store_order_dict else None),
                'has_job_done_otp': bool(str(task.get('job_done_otp') or '').strip()),
                'job_done_otp': str(task.get('job_done_otp') or '').strip() if str(task.get('accepted_by') or '') == str(request.user_id) else None,
                'job_done_at': str(task.get('job_done_at')) if task.get('job_done_at') else None,
                'job_otp_verified_at': str(task.get('job_otp_verified_at')) if task.get('job_otp_verified_at') else None,
                'service_reached_at': str(task.get('service_reached_at')) if task.get('service_reached_at') else None,
                'poster_phone': task.get('provider_phone') or '',
                'postedAt': _iso(task.get('posted_at')),
                'accepted_at': _iso(task.get('accepted_at')),
                'completed_at': _iso(task.get('completed_at')),
                'accepted_by': task.get('accepted_by'),
                'helper_id': task.get('accepted_by'),
                'helper_name': task.get('helper_name'),
                'helper_phone': task.get('helper_phone'),
                'helper_rating': float(task['helper_rating']) if task.get('helper_rating') else None,
                'helper_tasks_completed': task.get('helper_tasks_completed'),
                'poster_has_rated_helper': poster_has_rated_helper,
                'helper_has_rated_poster': helper_has_rated_poster,
                'provider': {
                    'id': task['posted_by'],
                    'name': task['provider_name'],
                    'phone': task['provider_phone'],
                    'rating': float(task['provider_rating'] or 0),
                    'tasksCompleted': task['provider_tasks']
                }
            }
        })


@app.route('/api/tasks/<int:task_id>/proofs', methods=['GET'])
@require_auth
def get_task_completion_proofs(task_id):
    """Return the helper's submitted completion proof for a task."""
    _ensure_completion_proof_column()
    try:
        with get_db() as (cursor, conn):
            cursor.execute(
                f'SELECT completion_proof FROM tasks WHERE id = {PH}',
                (task_id,)
            )
            row = cursor.fetchone()
        if not row:
            return jsonify({'success': True, 'proofs': []})
        proof = row['completion_proof'] if isinstance(row, dict) else row[0]
        proofs = [proof] if proof else []
        return jsonify({'success': True, 'proofs': proofs})
    except Exception as e:
        return jsonify({'success': True, 'proofs': []})


@app.route('/api/tasks/<int:task_id>/deliverable-file', methods=['GET'])
def download_task_deliverable_file(task_id):
    """Serve attached deliverable file (PDF, SVG, ZIP, image, etc.) for poster/partner."""
    import base64 as _b64
    from flask import Response
    _ensure_completion_proof_column()
    auth_header = request.headers.get('Authorization', '')
    token = auth_header.split(' ', 1)[1].strip() if auth_header.startswith('Bearer ') else (request.args.get('token') or '').strip()
    if not token:
        return jsonify({'success': False, 'message': 'Authentication required'}), 401
    try:
        payload = verify_token(token)
        uid = str(payload.get('user_id') or payload.get('sub') or '')
    except Exception:
        return jsonify({'success': False, 'message': 'Invalid token'}), 401

    with get_db() as (cursor, _):
        cursor.execute(
            f'SELECT posted_by, accepted_by, completion_proof, deliverable_file_name FROM tasks WHERE id = {PH}',
            (task_id,)
        )
        row = cursor.fetchone()
    if not row:
        return jsonify({'success': False, 'message': 'Task not found'}), 404
    t = dict_from_row(row)
    if uid not in (str(t.get('posted_by') or ''), str(t.get('accepted_by') or '')):
        return jsonify({'success': False, 'message': 'Access denied'}), 403
    proof = (t.get('completion_proof') or '').strip()
    if not proof.startswith('data:') or ',' not in proof:
        return jsonify({'success': False, 'message': 'No attached file found'}), 404
    header, b64_data = proof.split(',', 1)
    mime = header[5:].split(';')[0].strip() or 'application/octet-stream'
    try:
        raw_bytes = _b64.b64decode(b64_data)
    except Exception:
        return jsonify({'success': False, 'message': 'Corrupted file data'}), 500
    fname = (t.get('deliverable_file_name') or f'deliverable_{task_id}').replace('"', '')
    disp = 'inline' if mime in ('application/pdf', 'image/jpeg', 'image/png', 'image/webp', 'image/svg+xml') else 'attachment'
    return Response(
        raw_bytes,
        mimetype=mime,
        headers={'Content-Disposition': f'{disp}; filename="{fname}"'},
    )


@app.route('/api/tasks/<int:task_id>/complete', methods=['POST'])
@require_auth
def complete_task(task_id):
    """
    Mark task as completed (NO payment processing here).
    Payment is handled separately via /pay-helper when the poster clicks 'Pay Now'.
    - Sets task status to 'completed'
    - Creates a 'Pay Now' notification for the poster
    """
    _ensure_completion_proof_column()
    _ensure_photography_escrow_columns()
    try:
        print(f"\n{'='*60}")
        print(f"📋 Marking Task {task_id} as Completed")
        print(f"Helper: {request.user_id}")
        print('='*60)

        # Accept proof image + optional photography gallery link / freelancer deliverable URL & note
        import base64 as _b64
        proof_data_uri = None
        deliverable_file_name = None
        gallery_link = None
        deliverable_url = ''
        deliverable_note = ''
        content_type = request.content_type or ''
        if 'multipart/form-data' in content_type:
            f = request.files.get('proofImage') or request.files.get('deliverableFile')
            if f:
                raw = f.read()
                if len(raw) > 15 * 1024 * 1024:
                    return jsonify({'success': False, 'message': 'File too large (max 15 MB). Please share a Drive/cloud link for larger files.'}), 413
                fname = (f.filename or '').strip()
                deliverable_file_name = fname or None
                ext = os.path.splitext(fname)[1].lower() if fname else ''
                ext_mime_map = {
                    '.jpg': 'image/jpeg',
                    '.jpeg': 'image/jpeg',
                    '.png': 'image/png',
                    '.webp': 'image/webp',
                    '.gif': 'image/gif',
                    '.svg': 'image/svg+xml',
                    '.pdf': 'application/pdf',
                    '.zip': 'application/zip',
                    '.rar': 'application/vnd.rar',
                    '.ai': 'application/postscript',
                    '.eps': 'application/postscript',
                    '.psd': 'image/vnd.adobe.photoshop',
                    '.fig': 'application/octet-stream',
                    '.mp4': 'video/mp4',
                    '.mov': 'video/quicktime',
                    '.mp3': 'audio/mpeg',
                    '.wav': 'audio/wav',
                    '.doc': 'application/msword',
                    '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
                }
                raw_mime = (f.content_type or '').split(';')[0].strip().lower()
                if raw_mime and raw_mime != 'application/octet-stream':
                    mime = raw_mime
                else:
                    mime = ext_mime_map.get(ext, 'application/octet-stream')
                proof_data_uri = f'data:{mime};base64,{_b64.b64encode(raw).decode()}'
            gallery_link = (request.form.get('galleryLink') or request.form.get('gallery_link') or '').strip() or None
            deliverable_url = (request.form.get('deliverableUrl') or request.form.get('deliverable_url') or '').strip()
            deliverable_note = (request.form.get('deliverableNote') or request.form.get('deliverable_note') or '').strip()
        else:
            body = request.get_json(silent=True) or {}
            proof_data_uri = body.get('proofImage') or body.get('proof_image')
            deliverable_file_name = (body.get('deliverableFileName') or body.get('deliverable_file_name') or '').strip() or None
            gallery_link = (body.get('galleryLink') or body.get('gallery_link') or '').strip() or None
            deliverable_url = str(body.get('deliverableUrl') or body.get('deliverable_url') or '').strip()
            deliverable_note = str(body.get('deliverableNote') or body.get('deliverable_note') or '').strip()

        with get_db() as (cursor, conn):
            # Check if task exists and is accepted by current user (the helper)
            cursor.execute(f'''
                SELECT * FROM tasks WHERE id = {PH} AND accepted_by = {PH} AND status IN ({PH}, {PH})
            ''', (task_id, request.user_id, 'accepted', 'verify_pending'))
            task = cursor.fetchone()
            
            if not task:
                return jsonify({'success': False, 'message': 'Task not found or not accepted by you'}), 404
            
            task = dict_from_row(task)
            task_amount = float(task['price'])
            service_charge = float(task.get('service_charge', 0))
            total_task_value = task_amount + service_charge
            poster_id = task['posted_by']
            helper_id = request.user_id
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()

            # Enforce Stage-1 On-Site Shoot OTP release before Stage-2 completion on 2-stage photography bookings
            _is_photo_2s = _is_photography_category(task.get('category')) and (
                bool(task.get('is_two_stage_escrow')) or float(task.get('price') or 0) >= 2000.0
            )
            if _is_photo_2s and task.get('escrow_stage') not in ('stage1_released', 'stage2_released'):
                return jsonify({
                    'success': False,
                    'message': 'Complete Stage 1 On-Site Shoot OTP verification before submitting final gallery delivery.',
                }), 400
            
            # Calculate amounts for notification display
            _commission_rate, helper_total_deduction, _comm_label = calculate_helper_commission(
                task.get('category'), total_task_value
            )
            poster_fee = get_poster_platform_fee(task.get('category'))
            total_poster_cost = total_task_value + poster_fee
            helper_net_receives = round(total_task_value - helper_total_deduction, 2)
            
            print(f"\n💵 AMOUNTS (for notification):")
            print(f"   Total Task Value: ₹{total_task_value:.2f}")
            print(f"   Poster will pay: ₹{total_poster_cost:.2f} (incl. ₹{poster_fee:.0f} platform fee & GST)")
            print(f"   Helper commission tier: {_comm_label}")
            print(f"   Helper will receive: ₹{helper_net_receives:.2f}")
            
            # ===== UPDATE TASK STATUS TO 'completed' =====
            if gallery_link:
                cursor.execute(f'''
                    UPDATE tasks
                    SET status = 'completed',
                        completed_at = {PH},
                        completion_proof = COALESCE({PH}, completion_proof),
                        deliverable_file_name = COALESCE({PH}, deliverable_file_name),
                        gallery_link = {PH},
                        gallery_submitted_at = {PH},
                        deliverable_url = NULLIF({PH}, ''),
                        deliverable_note = NULLIF({PH}, ''),
                        revision_note = NULL
                    WHERE id = {PH}
                ''', (now, proof_data_uri, deliverable_file_name, html_escape(gallery_link), now, deliverable_url, deliverable_note, task_id))
            else:
                cursor.execute(f'''
                    UPDATE tasks
                    SET status = 'completed',
                        completed_at = {PH},
                        completion_proof = COALESCE({PH}, completion_proof),
                        deliverable_file_name = COALESCE({PH}, deliverable_file_name),
                        deliverable_url = NULLIF({PH}, ''),
                        deliverable_note = NULLIF({PH}, ''),
                        revision_note = NULL
                    WHERE id = {PH}
                ''', (now, proof_data_uri, deliverable_file_name, deliverable_url, deliverable_note, task_id))

            _cat_norm = str(task.get('category') or '').strip().lower()
            is_care_cat = _cat_norm in ('child_care', 'elder_care', 'pet_care', 'child care', 'elder care', 'pet care')
            care_otp = None
            if is_care_cat:
                care_otp = str(task.get('job_done_otp') or '').strip() or str(secrets.randbelow(9000) + 1000)
                cursor.execute(
                    f'''
                    UPDATE tasks
                    SET status = 'verify_pending',
                        verified_at = COALESCE(verified_at, {PH}),
                        job_done_at = COALESCE(job_done_at, {PH}),
                        job_done_otp = {PH}
                    WHERE id = {PH}
                    ''',
                    (now, now, care_otp, task_id),
                )
            is_prepaid_store = (
                bool(task.get('is_prepaid'))
                or task.get('order_type') == 'store_delivery'
                or _cat_norm in ('grocery', 'groceries', 'shopping')
            )
            if is_prepaid_store:
                auto_rel = (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=24)).isoformat()
                cursor.execute(
                    f'''
                    UPDATE task_escrow
                    SET proof_uploaded_at = {PH}, auto_release_at = {PH}, updated_at = {PH}
                    WHERE task_id = {PH}
                    ''',
                    (now, auto_rel, now, task_id),
                )
            
            print(f"   ✅ Task status updated to 'completed' (proof={'yes' if proof_data_uri else 'none'})")
            
            # ===== CREATE NOTIFICATION FOR POSTER =====
            cursor.execute(f'SELECT name FROM users WHERE id = {PH}', (helper_id,))
            helper_user_row = cursor.fetchone()
            helper_user = dict_from_row(helper_user_row) if helper_user_row else None
            helper_name = helper_user['name'] if helper_user else 'A Partner'
            
            import json
            if is_prepaid_store:
                action_data = json.dumps({
                    'type': 'confirm_received',
                    'label': '✅ Confirm Received',
                    'taskId': task_id,
                    'timestamp': now
                })
                poster_title = 'Delivery Proof Uploaded! 📦'
                poster_msg = f'{helper_name} uploaded delivery proof for "{task["title"]}". Verify & tap Received (auto-releases in 24h).'
                partner_msg = f'Delivery proof uploaded for "{task["title"]}". Payout of ₹{helper_net_receives:.2f} releases when poster taps Received (or auto-releases in 24h).'
            else:
                action_data = json.dumps({
                    'type': 'payment',
                    'label': '💳 Pay Now',
                    'taskId': task_id,
                    'amount': total_poster_cost,
                    'timestamp': now
                })
                poster_title = 'Task Completed! 💰'
                poster_msg = f'{helper_name} has completed your task "{task["title"]}". Please pay ₹{total_poster_cost:.2f} from your wallet.'
                partner_msg = f'You completed "{task["title"]}". Waiting for poster to pay ₹{helper_net_receives:.2f}.'
            
            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (poster_id, task_id, 'delivery_proof_uploaded' if is_prepaid_store else 'task_completed', 
                  poster_title,
                  poster_msg,
                  'unread', action_data, now))
            
            # Create confirmation notification for partner
            helper_data = json.dumps({
                'type': 'task',
                'label': '👁️ View Task',
                'taskId': task_id
            })
            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (helper_id, task_id, 'task_completed_helper',
                  'Task Done! ✅',
                  partner_msg,
                  'unread', helper_data, now))
            
            conn.commit()
            
            print(f"\n✅ TASK MARKED AS COMPLETED!")
            print(f"   Notification created for poster (ID: {poster_id}) with 'Pay Now' action")
            print(f"   Task status: accepted → completed")
            print('='*60 + "\n")

            # Send email notification to poster
            try:
                notify_task_completed_email(poster_id, helper_name, task['title'], task_amount, service_charge, poster_fee, total_poster_cost, task_id)
            except Exception:
                pass

            # FCM push — tell poster to confirm/pay
            try:
                if is_prepaid_store:
                    send_fcm_to_user(
                        poster_id,
                        'Order Delivered! 📦 Verify Proof',
                        f'{helper_name} delivered "{task["title"]}". Check proof photo and tap Verify to release payout.',
                        data={'type': 'delivery_proof_uploaded', 'task_id': str(task_id)},
                        channel='workmate4u_payment',
                        app_type='poster',
                    )
                else:
                    send_fcm_to_user(
                        poster_id,
                        'Task Completed! 💰 Pay Now',
                        f'{helper_name} completed "{task["title"]}". Please pay ₹{total_poster_cost:.2f}.',
                        data={'type': 'task_completed', 'task_id': str(task_id), 'amount': str(round(total_poster_cost, 2))},
                        channel='workmate4u_payment',
                    )
            except Exception:
                pass

            # FCM push — tell helper to wait for payment
            try:
                send_fcm_to_user(
                    helper_id,
                    'Delivery Done! ✅' if is_prepaid_store else 'Task Done! ✅ Awaiting Payment',
                    partner_msg if is_prepaid_store else f'You completed "{task["title"]}". Waiting for poster to pay ₹{helper_net_receives:.2f}.',
                    data={'type': 'task_completed_helper', 'task_id': str(task_id)},
                    channel='workmate4u_main',
                    app_type='partner' if is_prepaid_store else None,
                )
            except Exception:
                pass
            
            return jsonify({
                'success': True,
                'message': 'Task marked as completed. Poster has been notified to pay.',
                'taskId': task_id,
                'status': 'verify_pending' if care_otp else 'completed',
                'jobDoneOtp': care_otp,
                'totalPosterCost': total_poster_cost,
                'helperWillReceive': helper_net_receives
            }), 200
    
    except Exception as e:
        print(f"❌ Error completing task: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Failed to complete task: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/verify', methods=['POST'])
@require_auth
def verify_task(task_id):
    """
    NEW FLOW — Step 1: Helper clicks 'Verify Task Done'.
    - Sets task status: accepted → verify_pending
    - Sends 'Verify & Pay Now' notification to poster
    - Sends confirmation notification to helper
    """
    try:
        _ensure_verify_columns()
        _ensure_photography_escrow_columns()
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT * FROM tasks WHERE id = {PH} AND accepted_by = {PH} AND status IN ({PH}, {PH})
            ''', (task_id, request.user_id, 'accepted', 'verify_pending'))
            task = cursor.fetchone()
            if not task:
                return jsonify({'success': False, 'message': 'Task not found or not accepted by you'}), 404

            task = dict_from_row(task)
            _cat_norm = str(task.get('category') or '').strip().lower()
            if _cat_norm in ('grocery', 'groceries', 'shopping') or bool(task.get('is_prepaid')) or task.get('order_type') == 'store_delivery':
                return jsonify({
                    'success': False,
                    'message': 'Grocery & Shopping orders use upfront escrow; submit delivery proof via Delivered instead of Verify & Pay Now.'
                }), 400
            task_amount = float(task['price'])
            service_charge = float(task.get('service_charge', 0))
            total_task_value = task_amount + service_charge
            poster_id = task['posted_by']
            helper_id = request.user_id
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()

            # Calculate amounts for notification
            _commission_rate, helper_total_deduction, _comm_label = calculate_helper_commission(
                task.get('category'), total_task_value
            )
            poster_fee = get_poster_platform_fee(task.get('category'))
            total_poster_cost = total_task_value + poster_fee
            helper_net_receives = round(total_task_value - helper_total_deduction, 2)

            # Update task status to verify_pending
            cursor.execute(f'''
                UPDATE tasks SET status = 'verify_pending', verified_at = {PH}
                WHERE id = {PH}
            ''', (now, task_id))

            # Get helper name
            cursor.execute(f'SELECT name FROM users WHERE id = {PH}', (helper_id,))
            helper_row = cursor.fetchone()
            helper_name = (dict_from_row(helper_row) if helper_row else {}).get('name', 'Your helper')

            import json
            # Notify poster: Verify & Pay Now
            poster_action = json.dumps({
                'type': 'verify_and_pay',
                'label': '✅ Verify & Pay Now',
                'taskId': task_id,
                'amount': round(total_poster_cost, 2)
            })
            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (poster_id, task_id, 'verify_and_pay',
                  'Task Verified! ✅ Pay Now',
                  f'{helper_name} has verified your task "{task["title"]}" is done. Please pay ₹{total_poster_cost:.2f} to release payment.',
                  'unread', poster_action, now))

            # Notify helper: waiting for poster
            helper_action = json.dumps({
                'type': 'task',
                'label': '👁️ View Status',
                'taskId': task_id
            })
            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (helper_id, task_id, 'task_verify_sent',
                  'Verification Sent! ⏳',
                  f'You marked "{task["title"]}" as done. Waiting for poster to verify and pay ₹{helper_net_receives:.2f}.',
                  'unread', helper_action, now))

        print(f"✅ Task {task_id} verified by helper {helper_id}. Status: accepted → verify_pending")

        # FCM push — tell poster to verify and pay
        try:
            send_fcm_to_user(
                poster_id,
                'Verify & Pay Now ✅',
                f'{helper_name} verified "{task["title"]}" is done. Pay ₹{total_poster_cost:.2f} to release payment.',
                data={'type': 'verify_and_pay', 'task_id': str(task_id), 'amount': str(round(total_poster_cost, 2))},
                channel='workmate4u_payment',
            )
        except Exception:
            pass

        # FCM push — tell helper verification is sent
        try:
            send_fcm_to_user(
                helper_id,
                'Verification Sent! ⏳',
                f'You marked "{task["title"]}" as done. Waiting for poster to pay ₹{helper_net_receives:.2f}.',
                data={'type': 'task_verify_sent', 'task_id': str(task_id)},
                channel='workmate4u_main',
            )
        except Exception:
            pass

        return jsonify({
            'success': True,
            'message': 'Verification sent! Waiting for poster to pay.',
            'taskId': task_id,
            'status': 'verify_pending',
            'helperWillReceive': round(helper_net_receives, 2),
            'totalPosterCost': round(total_poster_cost, 2)
        }), 200

    except Exception as e:
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Failed to verify task: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/reach-location', methods=['POST'])
@require_auth
def mark_service_reached_location(task_id):
    """Home & Repair / Garage flow: Partner clicks 'Reach to Location' to notify Poster."""
    _ensure_verify_columns()
    with get_db() as (cursor, conn):
        cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
        row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Task not found'}), 404
        task = dict_from_row(row)
        if str(task.get('accepted_by') or '') != str(request.user_id):
            return jsonify({'success': False, 'message': 'Only the assigned partner can mark reached'}), 403

        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        reached_at = task.get('service_reached_at') or now
        if not task.get('service_reached_at'):
            cursor.execute(
                f'UPDATE tasks SET service_reached_at = COALESCE(service_reached_at, {PH}) WHERE id = {PH}',
                (now, task_id),
            )
            poster_id = task['posted_by']
            cursor.execute(f'SELECT name FROM users WHERE id = {PH}', (request.user_id,))
            helper_row = cursor.fetchone()
            helper_name = (dict_from_row(helper_row) if helper_row else {}).get('name', 'Your partner')

            import json
            payload_json = json.dumps({'type': 'partner_reached_location', 'taskId': task_id})
            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (
                poster_id,
                task_id,
                'partner_reached_location',
                'Partner Reached Location 📍',
                f'{helper_name} has reached your location for "{task["title"]}".',
                'unread',
                payload_json,
                now,
            ))
            conn.commit()
            try:
                send_fcm_to_user(
                    poster_id,
                    'Partner Reached Location 📍',
                    f'{helper_name} has reached your location for "{task["title"]}".',
                    data={'type': 'partner_reached_location', 'task_id': str(task_id)},
                    channel='workmate4u_main',
                    app_type='poster',
                )
            except Exception:
                pass
            try:
                socketio.emit('task_updated', {'taskId': task_id, 'serviceReachedAt': str(reached_at)}, room=f'task_{task_id}')
            except Exception:
                pass

        return jsonify({
            'success': True,
            'message': 'Poster notified that you reached the location.',
            'taskId': task_id,
            'serviceReachedAt': str(reached_at),
        }), 200


@app.route('/api/tasks/<int:task_id>/job-done', methods=['POST'])
@require_auth
def mark_job_done(task_id):
    """
    Home & Repair flow: Partner clicks 'Job Done' after finishing the work.
    - Generates a unique 4-digit OTP for this task (idempotent if already generated)
    - Sets task status: accepted -> verify_pending
    - Notifies Poster to enter the OTP shown by the Partner
    """
    try:
        _ensure_verify_columns()
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT * FROM tasks WHERE id = {PH} AND accepted_by = {PH} AND status IN ({PH}, {PH}, {PH})
            ''', (task_id, request.user_id, 'accepted', 'verify_pending', 'completed'))
            task = cursor.fetchone()
            if not task:
                return jsonify({'success': False, 'message': 'Task not found or not accepted by you'}), 404

            task = dict_from_row(task)
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            existing_otp = str(task.get('job_done_otp') or '').strip()
            otp = existing_otp if existing_otp else str(secrets.randbelow(9000) + 1000)
            job_done_at = task.get('job_done_at') or now

            if not existing_otp or task.get('status') in ('accepted', 'completed'):
                cursor.execute(f'''
                    UPDATE tasks
                    SET status = 'verify_pending',
                        verified_at = COALESCE(verified_at, {PH}),
                        job_done_at = COALESCE(job_done_at, {PH}),
                        job_done_otp = {PH}
                    WHERE id = {PH}
                ''', (now, now, otp, task_id))

                poster_id = task['posted_by']
                helper_id = request.user_id
                cursor.execute(f'SELECT name FROM users WHERE id = {PH}', (helper_id,))
                helper_row = cursor.fetchone()
                helper_name = (dict_from_row(helper_row) if helper_row else {}).get('name', 'Your partner')

                import json
                poster_action = json.dumps({
                    'type': 'verify_and_pay',
                    'label': 'Enter OTP & Pay',
                    'taskId': task_id,
                })
                cursor.execute(f'''
                    INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (poster_id, task_id, 'verify_and_pay',
                      'Job Done! Enter OTP',
                      f'{helper_name} marked "{task["title"]}" as Job Done. Enter the 4-digit OTP shown by your partner to verify and pay.',
                      'unread', poster_action, now))
                conn.commit()

                try:
                    send_fcm_to_user(
                        poster_id,
                        'Job Done! Enter OTP',
                        f'{helper_name} finished "{task["title"]}". Enter the 4-digit OTP to verify & pay.',
                        data={'type': 'verify_and_pay', 'task_id': str(task_id)},
                        channel='workmate4u_payment',
                        app_type='poster',
                    )
                    send_fcm_to_user(
                        helper_id,
                        'Job Done! Share OTP 🔐',
                        f'Share OTP {otp} with the poster for "{task["title"]}" to proceed to payment.',
                        data={'type': 'job_done_sent', 'task_id': str(task_id), 'otp': str(otp)},
                        channel='workmate4u_main',
                        app_type='partner',
                    )
                except Exception:
                    pass

            return jsonify({
                'success': True,
                'message': 'Job marked as done! Share the OTP with the poster.',
                'taskId': task_id,
                'status': 'verify_pending',
                'jobDoneOtp': otp,
                'jobDoneAt': str(job_done_at),
            }), 200
    except Exception as e:
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Failed to mark job done: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/verify-job-otp', methods=['POST'])
@require_auth
def verify_job_otp(task_id):
    """
    Home & Repair flow: Poster enters the 4-digit OTP shown by the Partner.
    Marks job_otp_verified_at so Poster can proceed to Razorpay payment.
    """
    try:
        _ensure_verify_columns()
        body = request.get_json(silent=True) or {}
        otp = str(body.get('otp') or '').strip()
        if not otp or len(otp) != 4:
            return jsonify({'success': False, 'message': 'Please enter the 4-digit OTP'}), 400

        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            task = dict_from_row(row)

            if str(task.get('posted_by') or '') != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only the task poster can verify OTP'}), 403

            expected_otp = str(task.get('job_done_otp') or '').strip()
            if not expected_otp:
                return jsonify({'success': False, 'message': 'Partner has not marked Job Done yet'}), 400

            if otp != expected_otp:
                return jsonify({'success': False, 'message': 'Invalid OTP. Please check with your partner and try again.'}), 400

            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            verified_at = task.get('job_otp_verified_at') or now
            if not task.get('job_otp_verified_at'):
                cursor.execute(f'''
                    UPDATE tasks SET job_otp_verified_at = {PH} WHERE id = {PH}
                ''', (now, task_id))
                conn.commit()
                helper_id = task.get('accepted_by')
                if helper_id:
                    try:
                        send_fcm_to_user(
                            helper_id,
                            'OTP Verified! ⏳',
                            f'Poster verified OTP for "{task["title"]}". Payment via Razorpay is in progress.',
                            data={'type': 'job_otp_verified', 'task_id': str(task_id)},
                            channel='workmate4u_payment',
                            app_type='partner',
                        )
                    except Exception:
                        pass

            return jsonify({
                'success': True,
                'message': 'OTP verified! Proceed to pay via Razorpay.',
                'taskId': task_id,
                'jobOtpVerifiedAt': str(verified_at),
            }), 200
    except Exception as e:
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Failed to verify OTP: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/request-revision', methods=['POST'])
@require_auth
def request_task_revision(task_id):
    """Freelancer Mode A: Poster requests a revision on submitted deliverable before payment."""
    try:
        _ensure_completion_proof_column()
        body = request.get_json(silent=True) or {}
        note = str(body.get('note') or body.get('revisionNote') or '').strip()
        if not note:
            return jsonify({'success': False, 'message': 'Please enter revision feedback'}), 400

        with get_db() as (cursor, conn):
            cursor.execute(
                f"SELECT id, posted_by, accepted_by, title, status, COALESCE(revision_count, 0) AS revision_count, COALESCE(max_revisions, 5) AS max_revisions FROM tasks WHERE id = {PH}",
                (task_id,),
            )
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            task = dict_from_row(row)
            if str(task.get('posted_by')) != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only the task poster can request a revision'}), 403
            if str(task.get('status') or '').lower() not in ('completed', 'verify_pending'):
                return jsonify({'success': False, 'message': 'Revision can only be requested while deliverable is under review'}), 400
            rev_cnt = int(task.get('revision_count') or 0)
            max_rev = int(task.get('max_revisions') or 5)
            if rev_cnt >= max_rev:
                return jsonify({'success': False, 'message': f'Maximum {max_rev} revisions reached for this project.'}), 409

            cursor.execute(
                f"UPDATE tasks SET status = 'accepted', revision_note = {PH}, revision_count = COALESCE(revision_count, 0) + 1, deliverable_url = NULL, deliverable_note = NULL, completion_proof = NULL WHERE id = {PH}",
                (note, task_id),
            )

            helper_id = task.get('accepted_by')
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            if helper_id:
                import json as _rj
                n_title = 'Revision Requested 🔄'
                n_body = f'Poster requested changes on "{task.get("title", "task")}": {note[:140]}'
                try:
                    cursor.execute(f'''
                        INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                        VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                    ''', (helper_id, task_id, 'revision_requested', n_title, n_body,
                          'unread', _rj.dumps({'type': 'revision_requested', 'taskId': str(task_id)}), now))
                except Exception:
                    pass
                conn.commit()
                try:
                    send_fcm_to_user(
                        helper_id,
                        n_title,
                        n_body,
                        data={'type': 'revision_requested', 'task_id': str(task_id)},
                        channel='workmate4u_main',
                        app_type='partner',
                    )
                except Exception:
                    pass
                try:
                    socketio.emit('task_updated', {
                        'task_id': str(task_id),
                        'status': 'accepted',
                        'revision_note': note,
                    })
                except Exception:
                    pass
            else:
                conn.commit()

        return jsonify({'success': True, 'message': 'Revision request sent to partner'})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/tasks/<int:task_id>/apply', methods=['POST'])
@require_auth
def apply_for_task(task_id):
    """Freelancer Mode: Partner applies to a task (max 20 applicants) with pitch + portfolio."""
    import json as _aj
    try:
        _ensure_applications_tables()
        body = request.get_json(silent=True) or {}
        proposal_note = str(body.get('proposalNote') or body.get('proposal_note') or '').strip()
        delivery_timeline = str(body.get('deliveryTimeline') or body.get('delivery_timeline') or '').strip()
        portfolio_url = str(body.get('portfolioUrl') or body.get('portfolio_url') or '').strip()
        portfolio_samples = body.get('portfolioSamples') or body.get('portfolio_samples')

        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT id, name, phone, kyc_status, physical_verification_status,
                       partner_onboarding_status, is_banned, is_suspended,
                       portfolio_url, portfolio_samples
                FROM users WHERE id = {PH}
            ''', (request.user_id,))
            u_row = cursor.fetchone()
            if not u_row:
                return jsonify({'success': False, 'message': 'User not found'}), 404
            u = dict_from_row(u_row)
            if u.get('is_banned') or u.get('is_suspended'):
                return jsonify({'success': False, 'message': 'Account is restricted from applying.'}), 403
            kyc_ok = str(u.get('kyc_status') or '').lower() in ('approved', 'verified')
            phy_ok = str(u.get('physical_verification_status') or '').lower() in ('approved', 'verified')
            onb_ok = str(u.get('partner_onboarding_status') or '').lower() in ('approved', 'verified')
            if not (kyc_ok or phy_ok or onb_ok):
                return jsonify({'success': False, 'message': 'Verification required before applying for projects.'}), 403

            cursor.execute(f'SELECT id, title, category, posted_by, status FROM tasks WHERE id = {PH}', (task_id,))
            t_row = cursor.fetchone()
            if not t_row:
                return jsonify({'success': False, 'message': 'Project not found'}), 404
            task = dict_from_row(t_row)
            if str(task.get('posted_by')) == str(request.user_id):
                return jsonify({'success': False, 'message': 'You cannot apply to your own project.'}), 400
            if str(task.get('status') or '').lower() != 'active':
                return jsonify({'success': False, 'message': 'This project is no longer accepting applications.'}), 409

            # Enforce one active/pending/processing task at a time for freelancer partners
            cursor.execute(f'''
                SELECT id FROM tasks
                WHERE CAST(accepted_by AS VARCHAR) = {PH}
                  AND LOWER(COALESCE(status, '')) IN (
                    'accepted', 'in_progress', 'submitted',
                    'verify_pending', 'pending_verification',
                    'revision_requested', 'completed'
                  )
                LIMIT 1
            ''', (str(request.user_id),))
            if cursor.fetchone():
                return jsonify({
                    'success': False,
                    'message': 'You already have an active task in progress. Complete it before applying for another.',
                }), 409

            cursor.execute(f'''
                SELECT id, status FROM task_applications
                WHERE task_id = {PH} AND CAST(partner_id AS VARCHAR) = {PH}
                  AND LOWER(COALESCE(status, 'pending')) NOT IN ('withdrawn', 'rejected')
            ''', (task_id, str(request.user_id)))
            if cursor.fetchone():
                return jsonify({'success': False, 'message': 'You have already applied for this project.'}), 409

            cursor.execute(f'''
                SELECT COUNT(*) AS cnt FROM task_applications
                WHERE task_id = {PH} AND LOWER(COALESCE(status, 'pending')) NOT IN ('withdrawn', 'rejected')
            ''', (task_id,))
            cnt_row = dict_from_row(cursor.fetchone() or {'cnt': 0})
            current_count = int(cnt_row.get('cnt') or 0)
            if current_count >= 20:
                return jsonify({
                    'success': False,
                    'message': 'Application limit (20/20) reached for this project.',
                    'applicationsFull': True,
                }), 409

            eff_url = portfolio_url or str(u.get('portfolio_url') or '').strip()
            if isinstance(portfolio_samples, list):
                eff_samples = _aj.dumps(portfolio_samples[:6])
            elif isinstance(u.get('portfolio_samples'), str) and u.get('portfolio_samples').strip():
                eff_samples = u.get('portfolio_samples')
            else:
                eff_samples = '[]'

            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(f'''
                INSERT INTO task_applications
                    (task_id, partner_id, proposal_note, delivery_timeline, portfolio_url, portfolio_samples, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'pending', {PH})
            ''', (task_id, str(request.user_id), proposal_note, delivery_timeline, eff_url, eff_samples, now))
            new_count = current_count + 1

            poster_id = task.get('posted_by')
            partner_name = u.get('name') or 'A Freelancer'
            if poster_id:
                n_title = f'New Applicant ({new_count}/20) 💼'
                n_body = f'{partner_name} applied for "{task.get("title", "your project")}". Review their profile & portfolio.'
                try:
                    cursor.execute(f'''
                        INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                        VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                    ''', (poster_id, task_id, 'new_applicant', n_title, n_body, 'unread',
                          _aj.dumps({'type': 'new_applicant', 'taskId': str(task_id)}), now))
                except Exception:
                    pass
                conn.commit()
                try:
                    send_fcm_to_user(
                        poster_id,
                        n_title,
                        n_body,
                        data={'type': 'new_applicant', 'task_id': str(task_id)},
                        channel='workmate4u_main',
                        app_type='poster',
                    )
                except Exception:
                    pass
                try:
                    socketio.emit('task_updated', {
                        'task_id': str(task_id),
                        'applicants_count': new_count,
                    })
                except Exception:
                    pass
            else:
                conn.commit()

        return jsonify({
            'success': True,
            'message': 'Application submitted!',
            'applicantsCount': new_count,
        }), 201
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/tasks/<int:task_id>/applications', methods=['GET'])
@require_auth
def get_task_applications(task_id):
    """Poster views up to 20 applicants with profile & portfolio details."""
    import json as _aj
    try:
        _ensure_applications_tables()
        with get_db() as (cursor, _):
            cursor.execute(f'SELECT id, posted_by, title, status FROM tasks WHERE id = {PH}', (task_id,))
            t_row = cursor.fetchone()
            if not t_row:
                return jsonify({'success': False, 'message': 'Project not found'}), 404
            task = dict_from_row(t_row)
            if str(task.get('posted_by')) != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only the project poster can view applicants.'}), 403

            cursor.execute(f'''
                SELECT ta.*, u.name AS partner_name, u.profile_photo AS partner_avatar,
                       COALESCE(u.rating, 5.0) AS rating,
                       COALESCE(u.tasks_completed, 0) AS tasks_completed,
                       u.partner_subcategory, u.physical_verification_status,
                       u.kyc_status, u.partner_onboarding_status,
                       u.portfolio_bio, u.portfolio_url AS user_portfolio_url,
                       u.portfolio_samples AS user_portfolio_samples
                FROM task_applications ta
                LEFT JOIN users u ON CAST(u.id AS VARCHAR) = CAST(ta.partner_id AS VARCHAR)
                WHERE ta.task_id = {PH}
                  AND LOWER(COALESCE(ta.status, 'pending')) NOT IN ('withdrawn', 'rejected')
                ORDER BY ta.created_at ASC
            ''', (task_id,))
            apps = []
            for raw in (cursor.fetchall() or []):
                r = dict_from_row(raw)
                raw_samples = r.get('portfolio_samples') or r.get('user_portfolio_samples') or '[]'
                try:
                    samples = _aj.loads(raw_samples) if isinstance(raw_samples, str) else (raw_samples or [])
                except Exception:
                    samples = []
                apps.append({
                    'id': r['id'],
                    'taskId': r['task_id'],
                    'partnerId': str(r['partner_id']),
                    'partnerName': r.get('partner_name') or 'Freelancer',
                    'partnerAvatar': r.get('partner_avatar') or '',
                    'rating': float(r.get('rating') or 5.0),
                    'tasksCompleted': int(r.get('tasks_completed') or 0),
                    'isVerified': (
                        str(r.get('physical_verification_status') or '').lower() in ('verified', 'approved')
                        or str(r.get('kyc_status') or '').lower() in ('verified', 'approved')
                        or str(r.get('partner_onboarding_status') or '').lower() in ('verified', 'approved')
                    ),
                    'partnerSubcategory': r.get('partner_subcategory') or '',
                    'proposalNote': r.get('proposal_note') or '',
                    'deliveryTimeline': r.get('delivery_timeline') or '',
                    'portfolioUrl': r.get('portfolio_url') or r.get('user_portfolio_url') or '',
                    'portfolioSamples': samples if isinstance(samples, list) else [],
                    'bio': r.get('portfolio_bio') or '',
                    'status': r.get('status') or 'pending',
                    'createdAt': r['created_at'].isoformat() if hasattr(r.get('created_at'), 'isoformat') else str(r.get('created_at') or ''),
                })
        return jsonify({'success': True, 'applications': apps})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/tasks/<int:task_id>/applications/<int:app_id>/accept', methods=['POST'])
@require_auth
def accept_task_applicant(task_id, app_id):
    """Poster reviews applicants and accepts/hires one specific Freelancer partner."""
    import json as _aj
    try:
        _ensure_applications_tables()
        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
            t_row = cursor.fetchone()
            if not t_row:
                return jsonify({'success': False, 'message': 'Project not found'}), 404
            task = dict_from_row(t_row)
            if str(task.get('posted_by')) != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only the project poster can hire a partner.'}), 403
            if str(task.get('status') or '').lower() != 'active':
                return jsonify({'success': False, 'message': 'A partner has already been hired for this project.'}), 409

            cursor.execute(f'''
                SELECT * FROM task_applications
                WHERE id = {PH} AND task_id = {PH}
            ''', (app_id, task_id))
            a_row = cursor.fetchone()
            if not a_row:
                return jsonify({'success': False, 'message': 'Application not found'}), 404
            app_rec = dict_from_row(a_row)
            partner_id = str(app_rec['partner_id'])

            # Check if this partner already has an active/pending/processing task
            cursor.execute(f'''
                SELECT id FROM tasks
                WHERE CAST(accepted_by AS VARCHAR) = {PH}
                  AND LOWER(COALESCE(status, '')) IN (
                    'accepted', 'in_progress', 'submitted',
                    'verify_pending', 'pending_verification',
                    'revision_requested', 'completed'
                  )
                LIMIT 1
            ''', (partner_id,))
            if cursor.fetchone():
                return jsonify({
                    'success': False,
                    'message': 'This freelancer is currently busy on another active project.',
                }), 409

            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(f'''
                UPDATE tasks
                SET status = 'accepted', accepted_by = {PH}, accepted_at = {PH}
                WHERE id = {PH} AND status = 'active'
            ''', (partner_id, now, task_id))
            cursor.execute(f"UPDATE task_applications SET status = 'accepted' WHERE id = {PH}", (app_id,))
            cursor.execute(f"UPDATE task_applications SET status = 'rejected' WHERE task_id = {PH} AND id != {PH} AND status = 'pending'", (task_id, app_id))

            # Notify hired freelancer
            n_title = 'You Were Hired! 🎉'
            n_body = f'Poster accepted your application for "{task.get("title", "project")}". Open Task In Progress to start.'
            try:
                cursor.execute(f'''
                    INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (partner_id, task_id, 'task_accepted', n_title, n_body, 'unread',
                      _aj.dumps({'type': 'task_accepted', 'taskId': str(task_id)}), now))
            except Exception:
                pass
            conn.commit()

            try:
                send_fcm_to_user(
                    partner_id,
                    n_title,
                    n_body,
                    data={'type': 'task_accepted', 'task_id': str(task_id)},
                    channel='workmate4u_main',
                    app_type='partner',
                )
            except Exception:
                pass
            try:
                socketio.emit('task_taken', {'task_id': str(task_id), 'accepted_by': partner_id})
                socketio.emit('task_updated', {'task_id': str(task_id), 'status': 'accepted', 'accepted_by': partner_id})
            except Exception:
                pass

        return jsonify({'success': True, 'message': 'Freelancer hired!', 'partnerId': partner_id})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/tasks/<int:task_id>/applications/<int:app_id>/reject', methods=['POST'])
@require_auth
def reject_task_applicant(task_id, app_id):
    """Poster rejects a pending applicant so a slot opens up for new applicants."""
    import json as _aj
    try:
        _ensure_applications_tables()
        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT id, title, posted_by, status FROM tasks WHERE id = {PH}', (task_id,))
            t_row = cursor.fetchone()
            if not t_row:
                return jsonify({'success': False, 'message': 'Project not found'}), 404
            task = dict_from_row(t_row)
            if str(task.get('posted_by')) != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only the project poster can reject an applicant.'}), 403
            if str(task.get('status') or '').lower() != 'active':
                return jsonify({'success': False, 'message': 'This project is no longer open for applications.'}), 409

            cursor.execute(f'''
                SELECT id, partner_id, status FROM task_applications
                WHERE id = {PH} AND task_id = {PH}
            ''', (app_id, task_id))
            a_row = cursor.fetchone()
            if not a_row:
                return jsonify({'success': False, 'message': 'Application not found'}), 404
            app_rec = dict_from_row(a_row)
            partner_id = str(app_rec['partner_id'])

            cursor.execute(f"UPDATE task_applications SET status = 'rejected' WHERE id = {PH}", (app_id,))
            cursor.execute(f'''
                SELECT COUNT(*) AS cnt FROM task_applications
                WHERE task_id = {PH} AND LOWER(COALESCE(status, 'pending')) NOT IN ('withdrawn', 'rejected')
            ''', (task_id,))
            cnt_row = dict_from_row(cursor.fetchone() or {'cnt': 0})
            remaining_count = int(cnt_row.get('cnt') or 0)

            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            n_title = 'Application Update'
            n_body = f'Your application for "{task.get("title", "project")}" was not selected by the poster.'
            try:
                cursor.execute(f'''
                    INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (partner_id, task_id, 'application_rejected', n_title, n_body, 'unread',
                      _aj.dumps({'type': 'application_rejected', 'taskId': str(task_id)}), now))
            except Exception:
                pass
            conn.commit()

            try:
                socketio.emit('task_updated', {
                    'task_id': str(task_id),
                    'applicants_count': remaining_count,
                })
            except Exception:
                pass

        return jsonify({
            'success': True,
            'message': 'Applicant rejected. A slot is now open for new applicants.',
            'applicantsCount': remaining_count,
        })
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/partner/portfolio', methods=['GET', 'POST'])
@require_auth
def partner_portfolio():
    """Get or update the authenticated Freelancer partner's portfolio."""
    import json as _aj
    try:
        _ensure_applications_tables()
        if request.method == 'GET':
            with get_db() as (cursor, _):
                cursor.execute(f'SELECT portfolio_bio, portfolio_url, portfolio_samples FROM users WHERE id = {PH}', (request.user_id,))
                row = dict_from_row(cursor.fetchone() or {})
            raw_samples = row.get('portfolio_samples') or '[]'
            try:
                samples = _aj.loads(raw_samples) if isinstance(raw_samples, str) else (raw_samples or [])
            except Exception:
                samples = []
            return jsonify({
                'success': True,
                'bio': row.get('portfolio_bio') or '',
                'portfolioUrl': row.get('portfolio_url') or '',
                'portfolioSamples': samples if isinstance(samples, list) else [],
            })

        body = request.get_json(silent=True) or {}
        bio = str(body.get('bio') or body.get('portfolioBio') or '').strip()
        url = str(body.get('portfolioUrl') or body.get('portfolio_url') or '').strip()
        samples = body.get('portfolioSamples') or body.get('portfolio_samples') or []
        samples_json = _aj.dumps(samples[:6] if isinstance(samples, list) else [])
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                UPDATE users
                SET portfolio_bio = {PH}, portfolio_url = {PH}, portfolio_samples = {PH}
                WHERE id = {PH}
            ''', (bio, url, samples_json, request.user_id))
            conn.commit()
        return jsonify({'success': True, 'message': 'Portfolio saved!'})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/tasks/my-applications', methods=['GET'])
@require_auth
def get_my_task_applications():
    """Partner views projects they have applied to."""
    try:
        _ensure_applications_tables()
        with get_db() as (cursor, _):
            cursor.execute(f'''
                SELECT ta.id AS application_id, ta.status AS application_status,
                       ta.proposal_note, ta.delivery_timeline, ta.created_at AS applied_at,
                       t.*, u.name AS poster_name
                FROM task_applications ta
                JOIN tasks t ON t.id = ta.task_id
                LEFT JOIN users u ON CAST(u.id AS VARCHAR) = CAST(t.posted_by AS VARCHAR)
                WHERE CAST(ta.partner_id AS VARCHAR) = {PH}
                  AND LOWER(COALESCE(ta.status, 'pending')) != 'withdrawn'
                ORDER BY ta.created_at DESC
            ''', (str(request.user_id),))
            items = []
            for raw in (cursor.fetchall() or []):
                r = dict_from_row(raw)
                items.append({
                    'applicationId': r.get('application_id'),
                    'applicationStatus': r.get('application_status') or 'pending',
                    'proposalNote': r.get('proposal_note') or '',
                    'deliveryTimeline': r.get('delivery_timeline') or '',
                    'appliedAt': r['applied_at'].isoformat() if hasattr(r.get('applied_at'), 'isoformat') else str(r.get('applied_at') or ''),
                    'id': r.get('id'),
                    'title': r.get('title') or '',
                    'description': r.get('description') or '',
                    'category': r.get('category') or '',
                    'price': float(r.get('price') or 0),
                    'status': r.get('status') or 'active',
                    'posterName': r.get('poster_name') or 'Poster',
                })
        return jsonify({'success': True, 'applications': items})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/tasks/<int:task_id>/mark-completed', methods=['POST'])
@require_auth
def mark_task_completed(task_id):
    """
    NEW FLOW — Step 3: Helper clicks 'Mark as Completed' after receiving payment.
    - Task status: payment_released → completed (final)
    - Increments tasks_completed + total_earnings for helper
    - Returns showRatingPopup flag to trigger optional rating
    - Task is deleted after 48 hours (via helper_final_completed_at)
    """
    try:
        _ensure_verify_columns()
        _ensure_photography_escrow_columns()
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT * FROM tasks WHERE id = {PH} AND accepted_by = {PH} AND status IN ({PH}, {PH})
            ''', (task_id, request.user_id, 'payment_released', 'paid'))
            task = cursor.fetchone()
            if not task:
                return jsonify({'success': False, 'message': 'Task not found or payment not yet released'}), 404

            task = dict_from_row(task)
            task_amount = float(task['price'])
            # Only apply service_charge for delivery-type tasks (new pricing model: non-delivery sc=0)
            _DELIVERY_CATS = {'delivery', 'pickup', 'transport', 'moving'}
            _category = task.get('category', 'other')
            _raw_sc = float(task.get('service_charge', 0))
            service_charge = _raw_sc if _category in _DELIVERY_CATS else 0.0
            total_task_value = task_amount + service_charge
            _commission_rate, helper_total_deduction, _comm_label = calculate_helper_commission(
                _category, total_task_value
            )
            helper_earnings = round(total_task_value - helper_total_deduction, 2)
            helper_id = request.user_id
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()

            # Set final completed status with 48h expiry anchor.
            # Use 'done' (not 'completed') so /user/tasks can return this in
            # a separate completedTasks field and the mobile moves the task to
            # the Completed tab — even after an app restart.
            cursor.execute(f'''
                UPDATE tasks SET status = 'done', helper_final_completed_at = {PH}, completed_at = {PH}
                WHERE id = {PH}
            ''', (now, now, task_id))

            # Increment tasks_completed and total_earnings for helper
            cursor.execute(f'''
                UPDATE users
                SET tasks_completed = COALESCE(tasks_completed, 0) + 1,
                    total_earnings = COALESCE(total_earnings, 0) + {PH}
                WHERE id = {PH}
            ''', (helper_earnings, helper_id))

            # Final completion notification for helper (DB)
            import json
            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (helper_id, task_id, 'task_final_completed',
                  'Task Completed! 🏆',
                  f'You\'ve successfully completed "{task["title"]}" and earned ₹{helper_earnings:.2f}. Great work!',
                  'unread', json.dumps({'type': 'task', 'taskId': task_id}), now))

            # Final completion notification for poster (DB)
            poster_id = task.get('posted_by')
            if poster_id:
                cursor.execute(f'''
                    INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (poster_id, task_id, 'task_final_completed_poster',
                      'All Done! ✅',
                      f'Your task "{task["title"]}" has been fully completed.',
                      'unread', json.dumps({'type': 'task', 'taskId': task_id}), now))

        print(f"✅ Task {task_id} final-completed by helper {helper_id}. Earned ₹{helper_earnings:.2f}")

        # FCM push — tell helper they finished and earned
        try:
            send_fcm_to_user(
                helper_id,
                'Task Complete! 🏆',
                f'You\'ve fully completed "{task["title"]}" and earned ₹{helper_earnings:.2f}. Awesome work!',
                data={'type': 'task_final_completed', 'task_id': str(task_id),
                      'earnings': str(round(helper_earnings, 2))},
                channel='workmate4u_payment',
                app_type='partner',
            )
        except Exception:
            pass

        # FCM push — tell poster the task is fully done
        poster_id = task.get('posted_by')
        if poster_id:
            try:
                send_fcm_to_user(
                    poster_id,
                    'All Done! ✅',
                    f'Your task "{task["title"]}" has been fully completed by the helper.',
                    data={'type': 'task_final_completed_poster', 'task_id': str(task_id)},
                    channel='workmate4u_main',
                    app_type='poster',
                )
            except Exception:
                pass

        return jsonify({
            'success': True,
            'message': 'Task completed! Great work!',
            'taskId': task_id,
            'status': 'completed',
            'helperEarnings': round(helper_earnings, 2),
            'showRatingPopup': True
        }), 200

    except Exception as e:
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Failed to mark completed: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/rate', methods=['POST'])
@require_auth
def rate_task_poster(task_id):
    """
    Bidirectional rating after task completion.
    Helper rates poster, OR poster rates helper — determined by who calls it.
    Body: {rating: int(1-5), review/comment: string (optional)}
    """
    try:
        _ensure_helper_ratings_review()
        data = request.get_json() or {}
        rating = data.get('rating')
        # Accept both 'review' and 'comment' field names
        review = (data.get('review') or data.get('comment') or '').strip()[:500]

        try:
            rating = int(rating)
            if rating < 1 or rating > 5:
                raise ValueError()
        except (TypeError, ValueError):
            return jsonify({'success': False, 'message': 'Rating must be 1–5'}), 400

        with get_db() as (cursor, conn):
            # Fetch the task — caller must be poster or helper, task must be in a terminal status
            cursor.execute(f'''
                SELECT id, title, posted_by, accepted_by, status FROM tasks
                WHERE id = {PH} AND status IN ({PH}, {PH}, {PH}, {PH}, {PH})
                  AND (posted_by = {PH} OR accepted_by = {PH})
            ''', (task_id, 'completed', 'done', 'payment_released', 'paid', 'verified',
                  request.user_id, request.user_id))
            task = cursor.fetchone()
            if not task:
                return jsonify({'success': False, 'message': 'Task not found or not eligible for rating'}), 404

            task = dict_from_row(task)
            rater_id = request.user_id
            poster_id = task['posted_by']
            helper_id = task['accepted_by']

            # Determine who is rating whom
            if rater_id == poster_id:
                # Poster rates helper
                rated_id = helper_id
                if not rated_id:
                    return jsonify({'success': False, 'message': 'No helper to rate'}), 400
            elif rater_id == helper_id:
                # Helper rates poster
                rated_id = poster_id
            else:
                return jsonify({'success': False, 'message': 'You are not a participant of this task'}), 403

            task_title = task.get('title', '')
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()

            # Check if already rated (one rating per rater per task)
            cursor.execute(f'SELECT id FROM helper_ratings WHERE task_id = {PH} AND rater_id = {PH}', (task_id, rater_id))
            if cursor.fetchone():
                return jsonify({'success': False, 'message': 'You already rated this task'}), 400

            # Insert rating (store task_title to survive task deletion)
            cursor.execute(f'''
                INSERT INTO helper_ratings (task_id, rater_id, rated_id, rating, review, task_title, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (task_id, rater_id, rated_id, rating, review, task_title, now))

            # Update rated user's average rating
            cursor.execute(f'''
                SELECT AVG(rating) as avg_r FROM helper_ratings WHERE rated_id = {PH}
            ''', (rated_id,))
            avg_row = dict_from_row(cursor.fetchone())
            avg_r = float(avg_row['avg_r'] or 5.0)
            cursor.execute(f'UPDATE users SET rating = {PH} WHERE id = {PH}', (round(avg_r, 2), rated_id))

        return jsonify({'success': True, 'message': 'Rating submitted. Thank you!'}), 200

    except Exception as e:
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Failed to submit rating: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/create-payment-order', methods=['POST'])
@require_auth
def create_payment_order(task_id):
    """Create a Razorpay order for task payment"""
    try:
        data = request.get_json(silent=True) or {}
        
        with get_db() as (cursor, conn):
            # Verify task exists and user is the poster
            cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
            task = cursor.fetchone()
            
            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            
            task = dict_from_row(task)
            
            if str(task['posted_by']) != str(request.user_id):
                return jsonify({'success': False, 'message': 'Only task poster can create payment order'}), 403
            
            if task['status'] not in ('verify_pending', 'completed'):
                return jsonify({'success': False, 'message': 'Task not ready for payment yet'}), 400

            task_amount = float(task['price'] or 0)
            _DELIVERY_CATS = {'delivery', 'pickup', 'transport', 'moving'}
            _category = str(task.get('category', 'other')).lower()
            _raw_sc = float(task.get('service_charge', 0) or 0)
            service_charge = _raw_sc if _category in _DELIVERY_CATS else 0.0
            poster_fee = get_poster_platform_fee(_category)
            _total_val = task_amount + service_charge
            _is_two_stage_stage2 = (
                _is_photography_category(_category)
                and (bool(task.get('is_two_stage_escrow')) or _total_val >= 2000.0)
                and task.get('escrow_stage') == 'stage1_released'
            )
            if _is_two_stage_stage2:
                _s1_gross = float(task.get('stage1_released_amount') or round(_total_val * 0.5, 2))
                computed_total = round(max(0.0, _total_val - _s1_gross) + poster_fee, 2)
            else:
                computed_total = round(_total_val + poster_fee, 2)
            amount = float(data.get('amount') or computed_total)
            if amount <= 0:
                return jsonify({'success': False, 'message': 'Invalid amount'}), 400
            
            # Create Razorpay order
            try:
                client, rzp_key_id = get_razorpay_client_and_key()
                if not client:
                    return jsonify({'success': False, 'message': 'Payment gateway credentials not configured'}), 503

                amount_paise = int(round(amount * 100))
                order_data = {
                    'amount': amount_paise,  # Convert to paise
                    'currency': 'INR',
                    'receipt': f'task_{task_id}_{request.user_id}',
                    'notes': {
                        'task_id': str(task_id),
                        'poster_id': str(request.user_id),
                        'helper_id': str(task['accepted_by'] or '')
                    }
                }
                
                order = client.order.create(data=order_data)
                
                print(f"✅ Razorpay order created: {order['id']}")
                
                return jsonify({
                    'success': True,
                    'razorpay_order_id': order['id'],
                    'razorpayOrderId': order['id'],
                    'razorpay_key_id': rzp_key_id,
                    'razorpayKeyId': rzp_key_id,
                    'amount': amount,
                    'amountPaise': amount_paise,
                    'currency': 'INR',
                    'message': 'Order created successfully'
                }), 200
                
            except Exception as razorpay_error:
                print(f"❌ Razorpay error: {razorpay_error}")
                return jsonify({
                    'success': False,
                    'message': f'Failed to create payment order: {razorpay_error}'
                }), 502
    
    except Exception as e:
        print(f"❌ Error creating payment order: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Server error: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/pay-helper', methods=['POST'])
@require_auth
def pay_helper(task_id):
    """
    Poster pays for verified task (NEW FLOW) or completed task (legacy flow).
    NEW FLOW: status verify_pending → payment_released (helper must then click Mark as Completed)
    LEGACY FLOW: status completed → paid (kept for backward compat)
    - Deduct 12% helper platform fee from helper wallet
    - Credit helper with task amount minus platform fee
    - Send platform income to Razorpay UPI
    - Poster Platform Fee: Flat ₹12 (inclusive of GST) across all categories
    """
    print(f"\n{'='*60}")
    print(f"💰 Payment Processing: Task {task_id}")
    print(f"Poster (payer): {request.user_id}")
    print('='*60)

    try:
        _ensure_verify_columns()
        _ensure_photography_escrow_columns()
        with get_db() as (cursor, _read_conn):
            cursor.execute(f'SELECT is_prepaid, order_type, status, posted_by FROM tasks WHERE id = {PH}', (task_id,))
            pre_row = cursor.fetchone()
            if pre_row:
                pre_t = dict_from_row(pre_row)
                if (bool(pre_t.get('is_prepaid')) or pre_t.get('order_type') == 'store_delivery') and pre_t.get('status') in ('verify_pending', 'completed') and str(pre_t.get('posted_by')) == str(request.user_id):
                    pre_escrow = True
                else:
                    pre_escrow = False
            else:
                pre_escrow = False
        if pre_escrow:
            from partner_marketplace import _poster_confirm_received
            return _poster_confirm_received(task_id)

        with get_db() as (cursor, conn):
            # Get task details
            cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
            task = cursor.fetchone()

            if not task:
                print(f"❌ Task {task_id} not found")
                return jsonify({'success': False, 'message': 'Task not found'}), 404

            task = dict_from_row(task)
            _cat_norm = str(task.get('category') or '').strip().lower()
            if _cat_norm in ('grocery', 'groceries', 'shopping') or bool(task.get('is_prepaid')) or task.get('order_type') == 'store_delivery':
                return jsonify({
                    'success': False,
                    'message': 'Old wallet payment is removed for Grocery & Shopping. Poster must verify proof to release escrow payout.'
                }), 400
            print(f"📋 Task: {task['title']}")
            print(f"   Status: {task['status']}")
            print(f"   Posted by: {task['posted_by']}")
            print(f"   Accepted by: {task['accepted_by']}")

            # Accept verify_pending (new flow) OR completed (legacy flow)
            is_new_flow = task['status'] in ('verify_pending', 'completed')
            if task['status'] not in ('verify_pending', 'completed'):
                print(f"❌ Task status not payable (status: {task['status']})")
                return jsonify({'success': False, 'message': 'Task must be verified or completed first'}), 400

            # Verify the poster is the one paying
            if task['posted_by'] != request.user_id:
                print(f"❌ Only task poster can pay (poster: {task['posted_by']}, requester: {request.user_id})")
                return jsonify({'success': False, 'message': 'Only task poster can pay'}), 403

            helper_id = task['accepted_by']
            task_amount = float(task['price'])
            # Only apply service_charge for delivery-type tasks (new pricing model: non-delivery sc=0)
            _DELIVERY_CATS = {'delivery', 'pickup', 'transport', 'moving'}
            _category = task.get('category', 'other')
            _raw_sc = float(task.get('service_charge', 0))
            service_charge = _raw_sc if _category in _DELIVERY_CATS else 0.0
            total_task_value = task_amount + service_charge
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()

            # Commission rates: Grocery & Shopping use 10% helper fee & ₹8 flat poster fee;
            # Photography uses sliding/capped commission (12% <= ₹3k, 9% ₹3k-₹10k, 7% cap ₹1.2k > ₹10k);
            # all other categories stay at 12% helper fee & flat ₹12 poster fee (incl. GST).
            _commission_rate, helper_total_deduction, _comm_label = calculate_helper_commission(
                _category, total_task_value
            )
            poster_deduction = get_poster_platform_fee(_category)

            _is_two_stage_stage2 = (
                _is_photography_category(_category)
                and (bool(task.get('is_two_stage_escrow')) or total_task_value >= 2000.0)
                and task.get('escrow_stage') == 'stage1_released'
            )
            if _is_two_stage_stage2:
                _s1_gross = float(task.get('stage1_released_amount') or round(total_task_value * 0.5, 2))
                _s1_p_net = float(task.get('stage1_partner_net') or 0.0)
                _s1_comm = round(max(0.0, _s1_gross - _s1_p_net), 2)
                _charge_task_now = round(max(0.0, total_task_value - _s1_gross), 2)
                _commission_now = round(max(0.0, helper_total_deduction - _s1_comm), 2)
            else:
                _charge_task_now = total_task_value
                _commission_now = helper_total_deduction

            total_poster_cost = _charge_task_now + poster_deduction
            
            print(f"\n💵 PAYMENT BREAKDOWN:")
            print(f"   Base Task Price: ₹{task_amount:.2f}")
            print(f"   Service Charge ({task.get('category', 'other')}): ₹{service_charge:.2f}")
            print(f"   ✨ TOTAL TASK VALUE: ₹{total_task_value:.2f}")
            print(f"   Helper Platform Fee ({_comm_label}): ₹{helper_total_deduction:.2f} (now: ₹{_commission_now:.2f})")
            print(f"   Poster Platform Fee (Flat ₹{poster_deduction:.0f}): ₹{poster_deduction:.2f}")
            print(f"   Total Poster Cost Now: ₹{total_poster_cost:.2f} (2-Stage Final: {_is_two_stage_stage2})")
            
            body = request.get_json(silent=True) or {}
            payment_method = str(body.get('paymentMethod') or body.get('payment_method') or '').strip().lower()
            rzp_order_id = str(body.get('razorpayOrderId') or body.get('razorpay_order_id') or '').strip()
            rzp_payment_id = str(body.get('razorpayPaymentId') or body.get('razorpay_payment_id') or '').strip()
            rzp_signature = str(body.get('razorpaySignature') or body.get('razorpay_signature') or '').strip()
            is_razorpay_payment = payment_method == 'razorpay' or bool(rzp_payment_id)

            if is_razorpay_payment:
                if not (rzp_order_id and rzp_payment_id and rzp_signature):
                    return jsonify({'success': False, 'message': 'Missing Razorpay payment details'}), 400
                try:
                    rzp_client, _ = get_razorpay_client_and_key()
                    if not rzp_client:
                        return jsonify({'success': False, 'message': 'Payment gateway credentials not configured'}), 503
                    rzp_client.utility.verify_payment_signature({
                        'razorpay_order_id': rzp_order_id,
                        'razorpay_payment_id': rzp_payment_id,
                        'razorpay_signature': rzp_signature,
                    })
                except Exception as sig_err:
                    print(f"❌ Razorpay signature verification failed: {sig_err}")
                    return jsonify({'success': False, 'message': 'Payment verification failed'}), 400

                poster_wallet = get_or_create_wallet(request.user_id)
                poster_balance = float(poster_wallet.get('balance', 0))
                poster_new_balance = poster_balance
                cursor.execute(f'''
                    UPDATE wallets
                    SET total_spent = total_spent + {PH}, updated_at = {PH}
                    WHERE id = {PH}
                ''', (_charge_task_now, now, poster_wallet.get('id')))
                cursor.execute(f'''
                    INSERT INTO wallet_transactions (
                        wallet_id, user_id, type, amount, balance_after,
                        description, reference_id, task_id, created_at
                    ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (
                    poster_wallet.get('id'), request.user_id, 'razorpay_payment',
                    total_poster_cost, poster_balance,
                    f'Razorpay {"Stage 2 gallery payment" if _is_two_stage_stage2 else "payment"} (incl. ₹{poster_deduction:.0f} platform fee & GST) for task #{task_id}: ₹{total_poster_cost:.2f}',
                    f'rzp-{rzp_payment_id}', task_id, now
                ))
            else:
                # ===== CHECK POSTER BALANCE FIRST =====
                poster_wallet = get_or_create_wallet(request.user_id)
                poster_balance = float(poster_wallet.get('balance', 0))
                poster_new_balance = poster_balance
                
                print(f"\n👤 Poster Balance Check:")
                print(f"   Current balance: ₹{poster_balance:.2f}")
                print(f"   Total cost: ₹{total_poster_cost:.2f}")
                
                if poster_balance < total_poster_cost:
                    print(f"❌ Insufficient balance! Need ₹{total_poster_cost:.2f}, have ₹{poster_balance:.2f}")
                    print('='*60 + "\n")
                    return jsonify({
                        'success': False, 
                        'message': f'Insufficient balance. Need ₹{total_poster_cost:.2f}, have ₹{poster_balance:.2f}'
                    }), 400
                
                # ===== POSTER WALLET OPERATIONS (deduct first) =====
                poster_new_balance = poster_balance - total_poster_cost
                
                print(f"\n👤 Poster Wallet Operations:")
                print(f"   Deducting task value: -₹{_charge_task_now:.2f}")
                if poster_deduction > 0:
                    print(f"   Deducting poster platform fee (Flat ₹{poster_deduction:.0f}): -₹{poster_deduction:.2f}")
                print(f"   Total deduction: -₹{total_poster_cost:.2f}")
                print(f"   Final balance: ₹{poster_new_balance:.2f}")
                
                cursor.execute(f'''
                    UPDATE wallets
                    SET balance = {PH}, total_spent = total_spent + {PH}, updated_at = {PH}
                    WHERE id = {PH}
                ''', (poster_new_balance, _charge_task_now, now, poster_wallet.get('id')))
                
                # Record poster payment transaction (for the task value)
                cursor.execute(f'''
                    INSERT INTO wallet_transactions (
                        wallet_id, user_id, type, amount, balance_after,
                        description, reference_id, task_id, created_at
                    ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (
                    poster_wallet.get('id'), request.user_id, 'debit',
                    _charge_task_now, poster_new_balance + poster_deduction,
                    f'{"Stage 2 gallery payment (remaining 50%)" if _is_two_stage_stage2 else "Task payment to helper"}: ₹{_charge_task_now:.2f}',
                    f'task-payment-{"stage2-" if _is_two_stage_stage2 else ""}{task_id}', task_id, now
                ))

                # Record poster platform fee transaction (Flat ₹12)
                if poster_deduction > 0:
                    cursor.execute(f'''
                        INSERT INTO wallet_transactions (
                            wallet_id, user_id, type, amount, balance_after,
                            description, reference_id, task_id, created_at
                        ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                    ''', (
                        poster_wallet.get('id'), request.user_id, 'debit',
                        poster_deduction, poster_new_balance,
                        f'Platform fee & GST (Flat ₹12): ₹{poster_deduction:.2f}',
                        f'task-platform-fee-{task_id}', task_id, now
                    ))
            
            # ===== HELPER WALLET OPERATIONS (credit after poster deducted) =====
            helper_wallet = get_or_create_wallet(helper_id, wallet_role='partner')
            helper_balance = float(helper_wallet.get('balance', 0))
            
            helper_balance_after_credit = helper_balance + _charge_task_now
            helper_new_balance = helper_balance_after_credit - _commission_now
            _helper_net_now = round(_charge_task_now - _commission_now, 2)
            
            print(f"\n👥 Helper Wallet Operations:")
            print(f"   Current balance: ₹{helper_balance:.2f}")
            print(f"   Adding task earning: +₹{_charge_task_now:.2f}")
            print(f"   Deducting commission ({_comm_label}): -₹{_commission_now:.2f}")
            print(f"   Final balance: ₹{helper_new_balance:.2f}")
            print(f"   ✨ Helper Net Earning Now: ₹{_helper_net_now:.2f}")
            
            cursor.execute(f'''
                UPDATE wallets
                SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH}
                WHERE id = {PH}
            ''', (helper_new_balance, _charge_task_now, now, helper_wallet.get('id')))
            
            # Record helper earning transaction
            cursor.execute(f'''
                INSERT INTO wallet_transactions (
                    wallet_id, user_id, type, amount, balance_after,
                    description, reference_id, task_id, created_at
                ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (
                helper_wallet.get('id'), helper_id, 'credit',
                _charge_task_now, helper_balance_after_credit,
                f'{"Stage 2 photography payout (final 50%)" if _is_two_stage_stage2 else "Task payment received (INCLUDING service charge)"}: ₹{_charge_task_now:.2f}',
                f'task-earning-{"stage2-" if _is_two_stage_stage2 else ""}{task_id}', task_id, now
            ))
            
            # Record helper commission deduction
            cursor.execute(f'''
                INSERT INTO wallet_transactions (
                    wallet_id, user_id, type, amount, balance_after,
                    description, reference_id, task_id, created_at
                ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (
                helper_wallet.get('id'), helper_id, 'deduction',
                -_commission_now, helper_new_balance,
                f'Platform commission ({_comm_label}): ₹{_commission_now:.2f}',
                f'task-commission-{"stage2-" if _is_two_stage_stage2 else ""}{task_id}', task_id, now
            ))
            
            # ===== COMPANY WALLET OPERATIONS =====
            # Company receives: Helper commission + Poster platform fee
            total_platform_income = _commission_now + poster_deduction
            
            company_wallet = get_or_create_wallet('1')
            company_balance = float(company_wallet.get('balance', 0))
            company_new_balance = company_balance + total_platform_income
            
            print(f"\n🏢 Company/Platform Income:")
            print(f"   Helper Commission ({_comm_label}): ₹{_commission_now:.2f}")
            print(f"   Poster Platform Fee (Flat ₹{poster_deduction:.0f}): ₹{poster_deduction:.2f}")
            print(f"   Total Platform Income: ₹{total_platform_income:.2f}")
            print(f"   Company balance: ₹{company_balance:.2f} → ₹{company_new_balance:.2f}")
            
            # Update company wallet
            cursor.execute(f'''
                UPDATE wallets
                SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH}
                WHERE id = {PH}
            ''', (company_new_balance, total_platform_income, now, company_wallet.get('id')))
            
            # Record helper commission transaction
            cursor.execute(f'''
                INSERT INTO wallet_transactions (
                    wallet_id, user_id, type, amount, balance_after,
                    description, reference_id, task_id, created_at
                ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (
                company_wallet.get('id'), '1', 'commission',
                _commission_now, company_balance + _commission_now,
                f'Helper commission ({_comm_label}) from task #{task_id}: ₹{_commission_now:.2f}',
                f'task-commission-{"stage2-" if _is_two_stage_stage2 else ""}{task_id}', task_id, now
            ))

            # Record poster platform fee transaction
            if poster_deduction > 0:
                cursor.execute(f'''
                    INSERT INTO wallet_transactions (
                        wallet_id, user_id, type, amount, balance_after,
                        description, reference_id, task_id, created_at
                    ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (
                    company_wallet.get('id'), '1', 'commission',
                    poster_deduction, company_new_balance,
                    f'Poster platform fee & GST (Flat ₹12) from task #{task_id}: ₹{poster_deduction:.2f}',
                    f'task-poster-fee-{task_id}', task_id, now
                ))
            
            # NOW: Send platform income to Razorpay UPI link (DISABLED FOR TESTING)
            print(f"\n🔄 Initiating UPI transfer to razorpay.me/@taskern...")
            amount_in_paise = int(total_platform_income * 100)
            
            # Temporarily mock the response for testing - skip actual Razorpay call
            upi_transfer_result = {
                'success': True,
                'message': 'UPI transfer initiated (test mode)',
                'transfer_id': f'test-transfer-{task_id}',
                'transfer_status': 'initiated'
            }
            print(f"✅ UPI TRANSFER INITIATED (test mode)")
            print(f"   Transfer ID: {upi_transfer_result.get('transfer_id')}")
            print(f"   Amount: ₹{total_platform_income:.2f}")
            print(f"   Status: {upi_transfer_result.get('transfer_status', 'initiated')}")

            helper_earnings = round(total_task_value - helper_total_deduction, 2)

            if is_new_flow:
                # NEW FLOW: payment_released — helper still needs to click "Mark as Completed"
                if _is_two_stage_stage2:
                    cursor.execute(f'''
                        UPDATE tasks
                        SET status = 'payment_released', payment_released_at = {PH},
                            escrow_stage = 'stage2_released', stage2_partner_net = {PH}
                        WHERE id = {PH}
                    ''', (now, _helper_net_now, task_id))
                else:
                    cursor.execute(f'''
                        UPDATE tasks SET status = 'payment_released', payment_released_at = {PH}
                        WHERE id = {PH}
                    ''', (now, task_id))
                # tasks_completed / total_earnings updated in /mark-completed instead
            else:
                # LEGACY FLOW: mark as paid immediately (old complete → pay path)
                cursor.execute(f'''
                    UPDATE tasks SET status = 'paid', paid_at = {PH}
                    WHERE id = {PH}
                ''', (now, task_id))
                cursor.execute(f'''
                    UPDATE users
                    SET tasks_completed = COALESCE(tasks_completed, 0) + 1,
                        total_earnings = COALESCE(total_earnings, 0) + {PH}
                    WHERE id = {PH}
                ''', (helper_earnings, helper_id))

            # Update poster's tasks_posted count
            cursor.execute(f'''
                UPDATE users
                SET tasks_posted = (
                    SELECT COUNT(*) FROM tasks WHERE posted_by = {PH} AND status IN ('accepted','completed','paid','verify_pending','payment_released')
                )
                WHERE id = {PH}
            ''', (request.user_id, request.user_id))

            # Clear payment / verify notification for poster
            cursor.execute(f'''
                DELETE FROM notifications
                WHERE task_id = {PH} AND user_id = {PH} AND notification_type IN ('task_completed', 'verify_and_pay')
            ''', (task_id, request.user_id))

            import json
            # Full breakdown payload — used by the frontend "Payment Received" popup.
            _breakdown_base = {
                'taskId': task_id,
                'taskTitle': task['title'],
                'taskAmount': round(task_amount, 2),
                'serviceCharge': round(service_charge, 2),
                'posterFee': round(poster_deduction, 2),
                'totalTaskValue': round(total_task_value, 2),
                'totalPosterCost': round(total_poster_cost, 2),
                'helperEarnings': round(helper_earnings, 2),
                'commission': round(helper_total_deduction, 2),
                'commissionPct': round(_commission_rate * 100),
                'posterFeeFlat': round(poster_deduction, 2),
                'helperNewBalance': round(helper_new_balance, 2),
            }
            if is_new_flow:
                # NEW FLOW: Tell helper to mark as completed
                helper_notif_data = json.dumps({
                    **_breakdown_base,
                    'type': 'mark_complete',
                    'label': '🎉 Mark as Completed',
                    'amount': round(helper_earnings, 2)
                })
                cursor.execute(f'''
                    INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (helper_id, task_id, 'payment_released',
                      'Payment Released! 🎉 Mark as Completed',
                      f'₹{helper_earnings:.2f} has been released to your wallet for "{task["title"]}". Tap to mark the task as completed.',
                      'unread', helper_notif_data, now))
            else:
                # LEGACY FLOW: Payment received
                cursor.execute(f'''
                    INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (helper_id, task_id, 'payment_received',
                      'Payment Received! 💰',
                      f'You received ₹{helper_earnings:.2f} for completing "{task["title"]}".',
                      'unread', json.dumps({
                          **_breakdown_base,
                          'type': 'payment_received',
                          'label': '💰 View Breakdown',
                          'amount': round(helper_earnings, 2)
                      }), now))

            # Create "Payment Done" notification for poster
            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (request.user_id, task_id, 'payment_done',
                  'Payment Done! ✅',
                  f'You paid ₹{total_poster_cost:.2f} for "{task["title"]}". Payment released to helper.',
                  'unread', json.dumps({'type': 'success', 'taskId': task_id, 'amount': total_poster_cost}), now))

            conn.commit()

            final_status = 'payment_released' if is_new_flow else 'paid'
            print(f"\n✅ PAYMENT COMPLETE!")
            print(f"   Task status: {task['status']} → {final_status}")
            print(f"   Helper final balance: ₹{helper_new_balance:.2f}")
            print(f"   Poster final balance: ₹{poster_new_balance:.2f}")
            print(f"   Company final balance: ₹{company_new_balance:.2f}")
            print('='*60 + "\n")

            # Send email notification to helper
            try:
                notify_payment_received_email(helper_id, task['title'], helper_earnings,
                    task_amount=task_amount, service_charge=service_charge,
                    commission=helper_total_deduction)
            except Exception:
                pass

            # FCM push — tell helper payment released / received
            try:
                if is_new_flow:
                    send_fcm_to_user(
                        helper_id,
                        'Wallet Credited! 💰 Payment Released',
                        f'₹{helper_earnings:.2f} credited to your wallet for "{task["title"]}". Tap to mark task as completed.',
                        data={'type': 'payment_released', 'task_id': str(task_id), 'amount': str(round(helper_earnings, 2))},
                        channel='workmate4u_payment',
                        app_type='partner',
                    )
                else:
                    send_fcm_to_user(
                        helper_id,
                        'Wallet Credited! 💰',
                        f'You received ₹{helper_earnings:.2f} for "{task["title"]}".',
                        data={'type': 'payment_received', 'task_id': str(task_id), 'amount': str(round(helper_earnings, 2))},
                        channel='workmate4u_payment',
                        app_type='partner',
                    )
            except Exception:
                pass

            # FCM push — confirm payment to poster
            try:
                send_fcm_to_user(
                    request.user_id,
                    'Payment Done! ✅',
                    f'You paid ₹{total_poster_cost:.2f} for "{task["title"]}". Helper has been notified.',
                    data={'type': 'payment_done', 'task_id': str(task_id), 'amount': str(round(total_poster_cost, 2))},
                    channel='workmate4u_payment',
                    app_type='poster',
                )
            except Exception:
                pass

            return jsonify({
                'success': True,
                'message': 'Payment successful! Helper has been notified.' if is_new_flow else 'Payment successful and funds transferred',
                'taskId': task_id,
                'status': final_status,
                'amount': task_amount,
                'serviceCharge': service_charge,
                'totalTaskValue': total_task_value,
                'helperEarnings': round(_helper_net_now if _is_two_stage_stage2 else helper_earnings, 2),
                'totalHelperEarnings': round(helper_earnings, 2),
                'helperCommission': round(_commission_now, 2),
                'totalHelperCommission': round(helper_total_deduction, 2),
                'isTwoStageEscrow': _is_two_stage_stage2,
                'escrowStage': 'stage2_released' if _is_two_stage_stage2 else task.get('escrow_stage'),
                'stage2PartnerNet': round(_helper_net_now, 2) if _is_two_stage_stage2 else None,
                'posterFee': poster_deduction,
                'platformIncome': total_platform_income,
                'helperNewBalance': helper_new_balance,
                'posterNewBalance': poster_new_balance,
                'companyNewBalance': company_new_balance,
                'upiTransferStatus': upi_transfer_result.get('transfer_status', 'initiated'),
                'requiresMarkComplete': is_new_flow
            }), 200

    except Exception as e:
        print(f"❌ Payment error: {e}")
        import traceback
        traceback.print_exc()
        print('='*60 + "\n")
        return jsonify({'success': False, 'message': f'Payment failed: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/photography/stage1-verify', methods=['POST'])
@require_auth
def photography_stage1_verify(task_id):
    """Partner verifies Poster's 4-digit Stage-1 Shoot Completion OTP to release 50% on-site payout."""
    _ensure_photography_escrow_columns()
    try:
        body = request.get_json(silent=True) or {}
        submitted_otp = str(body.get('otp') or body.get('stage1Otp') or '').strip()
        if len(submitted_otp) != 4 or not submitted_otp.isdigit():
            return jsonify({'success': False, 'message': 'Please enter the 4-digit Stage-1 Shoot OTP.'}), 400

        with get_db() as (cursor, conn):
            cursor.execute(
                f'SELECT * FROM tasks WHERE id = {PH} AND accepted_by = {PH}',
                (task_id, request.user_id),
            )
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'Task not found or not assigned to you.'}), 404
            task = dict_from_row(row)

            if task.get('status') not in ('accepted', 'in_progress'):
                return jsonify({'success': False, 'message': 'Stage-1 OTP can only be verified while shoot is in progress.'}), 400

            task_amount = float(task.get('price') or 0)
            service_charge = float(task.get('service_charge') or 0)
            total_task_value = task_amount + service_charge
            if not (_is_photography_category(task.get('category')) and (bool(task.get('is_two_stage_escrow')) or total_task_value >= 2000.0)):
                return jsonify({'success': False, 'message': '2-stage escrow applies to Photography bookings of ₹2,000 or more.'}), 400

            if task.get('escrow_stage') in ('stage1_released', 'stage2_released'):
                return jsonify({'success': False, 'message': 'Stage-1 payout has already been released.'}), 400

            expected_otp = str(task.get('stage1_otp') or '').strip()
            if not expected_otp or submitted_otp != expected_otp:
                return jsonify({'success': False, 'message': 'Invalid Stage-1 Shoot OTP. Please confirm with Poster.'}), 400

            _eff_rate, total_commission, comm_label = calculate_helper_commission(task.get('category'), total_task_value)
            stage1_gross = round(total_task_value * 0.5, 2)
            stage1_commission = round(total_commission * 0.5, 2)
            stage1_partner_net = round(stage1_gross - stage1_commission, 2)

            poster_id = task['posted_by']
            helper_id = request.user_id
            poster_wallet = get_or_create_wallet(poster_id)
            poster_balance = float(poster_wallet.get('balance', 0))
            if poster_balance < stage1_gross:
                return jsonify({
                    'success': False,
                    'message': f'Poster wallet balance is low (need ₹{stage1_gross:.0f} for Stage-1 release). Ask Poster to top up ₹{(stage1_gross - poster_balance):.0f}.',
                }), 400

            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            poster_new_balance = round(poster_balance - stage1_gross, 2)
            cursor.execute(
                f'UPDATE wallets SET balance = {PH}, total_spent = total_spent + {PH}, updated_at = {PH} WHERE id = {PH}',
                (poster_new_balance, stage1_gross, now, poster_wallet.get('id')),
            )
            cursor.execute(
                f'''INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, reference_id, task_id, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})''',
                (
                    poster_wallet.get('id'), poster_id, 'debit', stage1_gross, poster_new_balance,
                    f'Stage 1 photography payout (50% on-site shoot): ₹{stage1_gross:.2f}',
                    f'task-payment-stage1-{task_id}', task_id, now,
                ),
            )

            helper_wallet = get_or_create_wallet(helper_id, wallet_role='partner')
            helper_balance = float(helper_wallet.get('balance', 0))
            helper_after_credit = round(helper_balance + stage1_gross, 2)
            helper_new_balance = round(helper_after_credit - stage1_commission, 2)
            cursor.execute(
                f'UPDATE wallets SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH} WHERE id = {PH}',
                (helper_new_balance, stage1_gross, now, helper_wallet.get('id')),
            )
            cursor.execute(
                f'''INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, reference_id, task_id, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})''',
                (
                    helper_wallet.get('id'), helper_id, 'credit', stage1_gross, helper_after_credit,
                    f'Stage 1 photography payout (50% on-site): ₹{stage1_gross:.2f}',
                    f'task-earning-stage1-{task_id}', task_id, now,
                ),
            )
            cursor.execute(
                f'''INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, reference_id, task_id, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})''',
                (
                    helper_wallet.get('id'), helper_id, 'deduction', -stage1_commission, helper_new_balance,
                    f'Stage 1 platform commission ({comm_label}): ₹{stage1_commission:.2f}',
                    f'task-commission-stage1-{task_id}', task_id, now,
                ),
            )

            company_wallet = get_or_create_wallet('1')
            company_balance = float(company_wallet.get('balance', 0))
            company_new_balance = round(company_balance + stage1_commission, 2)
            cursor.execute(
                f'UPDATE wallets SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH} WHERE id = {PH}',
                (company_new_balance, stage1_commission, now, company_wallet.get('id')),
            )
            cursor.execute(
                f'''INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, reference_id, task_id, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})''',
                (
                    company_wallet.get('id'), '1', 'commission', stage1_commission, company_new_balance,
                    f'Stage 1 helper commission ({comm_label}) from task #{task_id}: ₹{stage1_commission:.2f}',
                    f'task-commission-stage1-{task_id}', task_id, now,
                ),
            )

            cursor.execute(
                f'''
                UPDATE tasks
                SET is_two_stage_escrow = {PH},
                    escrow_stage = 'stage1_released',
                    stage1_released_at = {PH},
                    stage1_released_amount = {PH},
                    stage1_partner_net = {PH}
                WHERE id = {PH}
                ''',
                (True if PH == '%s' else 1, now, stage1_gross, stage1_partner_net, task_id),
            )

            import json as _json_s1
            cursor.execute(
                f'''INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})''',
                (
                    poster_id, task_id, 'photography_stage1_released',
                    'Stage 1 Shoot Paid (50%) 📸',
                    f'Shoot OTP verified for "{task["title"]}". ₹{stage1_gross:.0f} (50%) released to photographer; remaining 50% unlocks after edited gallery delivery.',
                    'unread', _json_s1.dumps({'type': 'task', 'taskId': task_id}), now,
                ),
            )
            cursor.execute(
                f'''INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})''',
                (
                    helper_id, task_id, 'photography_stage1_released',
                    'Stage 1 Payout Credited! 💰',
                    f'₹{stage1_partner_net:.2f} (50% net) credited for on-site shoot "{task["title"]}". Submit edited gallery link to unlock the remaining 50%.',
                    'unread', _json_s1.dumps({'type': 'task', 'taskId': task_id}), now,
                ),
            )
            conn.commit()

        try:
            send_fcm_to_user(
                poster_id,
                'Stage 1 Paid (50%) 📸',
                f'On-site shoot OTP verified for "{task["title"]}". Remaining 50% stays protected until gallery delivery.',
                data={'type': 'photography_stage1_released', 'task_id': str(task_id)},
                channel='workmate4u_payment',
                app_type='poster',
            )
            send_fcm_to_user(
                helper_id,
                'Stage 1 Payout Credited! 💰',
                f'₹{stage1_partner_net:.2f} (50% net) credited! Submit your edited gallery link to unlock the remaining 50%.',
                data={'type': 'photography_stage1_released', 'task_id': str(task_id)},
                channel='workmate4u_payment',
            )
            socketio.emit('task_updated', {'taskId': task_id, 'escrowStage': 'stage1_released'}, room=f'task_{task_id}')
        except Exception:
            pass

        return jsonify({
            'success': True,
            'message': f'Stage-1 OTP verified! ₹{stage1_partner_net:.2f} (50% net) credited to your wallet.',
            'taskId': task_id,
            'escrowStage': 'stage1_released',
            'stage1Gross': stage1_gross,
            'stage1Commission': stage1_commission,
            'stage1PartnerNet': stage1_partner_net,
            'commissionTier': comm_label,
        }), 200
    except Exception as e:
        print(f"❌ photography_stage1_verify error: {e}")
        import traceback; traceback.print_exc()
        return jsonify({'success': False, 'message': f'Stage-1 verification failed: {str(e)}'}), 500


@app.route('/api/tasks/<int:task_id>/photography/submit-gallery', methods=['POST'])
@require_auth
def photography_submit_gallery(task_id):
    """Partner submits final edited gallery link + optional preview photo to unlock Stage-2 release."""
    _ensure_completion_proof_column()
    _ensure_photography_escrow_columns()
    try:
        import base64 as _b64
        proof_data_uri = None
        content_type = request.content_type or ''
        if 'multipart/form-data' in content_type:
            f = request.files.get('proofImage')
            if f:
                raw = f.read()
                mime = (f.content_type or 'image/jpeg').split(';')[0].strip()
                proof_data_uri = f'data:{mime};base64,{_b64.b64encode(raw).decode()}'
            gallery_link = (request.form.get('galleryLink') or request.form.get('gallery_link') or '').strip()
        else:
            body = request.get_json(silent=True) or {}
            proof_data_uri = body.get('proofImage') or body.get('proof_image')
            gallery_link = str(body.get('galleryLink') or body.get('gallery_link') or '').strip()

        if not gallery_link:
            return jsonify({'success': False, 'message': 'Please provide the cloud gallery link (Google Drive / Dropbox / Photos).'}), 400

        with get_db() as (cursor, conn):
            cursor.execute(
                f'SELECT * FROM tasks WHERE id = {PH} AND accepted_by = {PH} AND status IN ({PH}, {PH})',
                (task_id, request.user_id, 'accepted', 'in_progress'),
            )
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'Task not found or not accepted by you.'}), 404
            task = dict_from_row(row)

            if _is_photography_category(task.get('category')) and (
                bool(task.get('is_two_stage_escrow')) or float(task.get('price') or 0) >= 2000.0
            ):
                if task.get('escrow_stage') not in ('stage1_released', 'stage2_released'):
                    return jsonify({
                        'success': False,
                        'message': 'Verify Stage-1 On-Site Shoot OTP with the Poster first before submitting final gallery.',
                    }), 400

            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(
                f'''
                UPDATE tasks
                SET status = 'completed',
                    completed_at = {PH},
                    completion_proof = COALESCE({PH}, completion_proof),
                    gallery_link = {PH},
                    gallery_submitted_at = {PH}
                WHERE id = {PH}
                ''',
                (now, proof_data_uri, html_escape(gallery_link), now, task_id),
            )

            poster_id = task['posted_by']
            total_task_value = float(task.get('price') or 0) + float(task.get('service_charge') or 0)
            s1_gross = float(task.get('stage1_released_amount') or round(total_task_value * 0.5, 2))
            remaining_now = round(max(0.0, total_task_value - s1_gross) + 12.0, 2)

            import json as _json_g
            cursor.execute(
                f'''INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})''',
                (
                    poster_id, task_id, 'task_completed',
                    'Edited Gallery Ready! 📸 Verify & Pay Stage 2',
                    f'Photographer delivered edited gallery for "{task["title"]}". Review and pay final ₹{remaining_now:.0f} (incl. ₹12 fee).',
                    'unread', _json_g.dumps({'type': 'pay_now', 'label': '💳 Review & Pay Final 50%', 'taskId': task_id, 'amount': remaining_now}), now,
                ),
            )
            conn.commit()

        try:
            send_fcm_to_user(
                poster_id,
                'Edited Gallery Ready! 📸',
                f'Review your edited photos for "{task["title"]}" and release final ₹{remaining_now:.0f}.',
                data={'type': 'task_completed', 'task_id': str(task_id)},
                channel='workmate4u_main',
                app_type='poster',
            )
            socketio.emit('task_updated', {'taskId': task_id, 'status': 'completed', 'gallerySubmitted': True}, room=f'task_{task_id}')
        except Exception:
            pass

        return jsonify({
            'success': True,
            'message': 'Edited gallery submitted! Waiting for Poster to verify & release Stage-2 payment.',
            'taskId': task_id,
            'status': 'completed',
            'galleryLink': gallery_link,
        }), 200
    except Exception as e:
        print(f"❌ photography_submit_gallery error: {e}")
        import traceback; traceback.print_exc()
        return jsonify({'success': False, 'message': f'Gallery submission failed: {str(e)}'}), 500


@app.route('/api/user/tasks', methods=['GET'])
@require_auth
def get_user_tasks():
    """Get current user's tasks"""
    _ensure_photography_escrow_columns()
    # Throttle the 48h cleanup: run at most once every 5 minutes per process
    global _last_user_tasks_cleanup
    _run_48h_cleanup = False
    try:
        import datetime as _dt_utc
        _now_utc = _dt_utc.datetime.now(_dt_utc.timezone.utc)
        if _last_user_tasks_cleanup is None or (_now_utc - _last_user_tasks_cleanup).total_seconds() > 300:
            _last_user_tasks_cleanup = _now_utc
            _run_48h_cleanup = True
    except Exception:
        pass

    with get_db() as (cursor, conn):
        if _run_48h_cleanup:
            # Run cleanup in a background thread so it never delays the response.
            def _bg_cleanup():
                try:
                    import datetime as _dt_c
                    with get_db() as (_cc, _cn):
                        if config.USE_POSTGRES:
                            cutoff_expr = "NOW() - INTERVAL '48 hours'"
                        else:
                            cutoff_expr = "datetime('now', '-48 hours')"
                        _cc.execute(f"SELECT id FROM tasks WHERE status = 'paid' AND paid_at < {cutoff_expr}")
                        old_ids = [str(r['id'] if isinstance(r, dict) else r[0]) for r in _cc.fetchall()]
                        if old_ids:
                            _safe_delete_tasks(_cc, old_ids)
                            _cc.execute(f"DELETE FROM tasks WHERE id IN ({','.join(old_ids)})")
                        _cc.execute(f"SELECT id FROM tasks WHERE status = 'done' AND helper_final_completed_at IS NOT NULL AND helper_final_completed_at < {cutoff_expr}")
                        done_ids = [str(r['id'] if isinstance(r, dict) else r[0]) for r in _cc.fetchall()]
                        if done_ids:
                            _safe_delete_tasks(_cc, done_ids)
                            _cc.execute(f"DELETE FROM tasks WHERE id IN ({','.join(done_ids)})")
                except Exception as _ce:
                    print(f'[cleanup] 48h cleanup error: {_ce}')
            import threading as _th
            _th.Thread(target=_bg_cleanup, daemon=True).start()

        # Posted tasks — active only; exclude admin-removed, completed and cancelled tasks.
        cursor.execute(f'''
            SELECT t.*, u.name as helper_name, u.phone as helper_phone,
                   u.rating as helper_rating, u.tasks_completed as helper_tasks_completed
            FROM tasks t
            LEFT JOIN users u ON t.accepted_by = u.id
            WHERE t.posted_by = {PH}
              AND t.status NOT IN (
                'removed', 'flagged', 'suspicious',
                'done', 'finished', 'paid', 'verified', 'payment_released',
                'cancelled', 'poster_cancelled', 'rejected', 'expired'
              )
            ORDER BY t.posted_at DESC
        ''', (request.user_id,))
        posted = []
        for t in cursor.fetchall():
            row_d = dict_from_row(t)
            row_d['has_job_done_otp'] = bool(str(row_d.get('job_done_otp') or '').strip())
            row_d.pop('job_done_otp', None)
            posted.append(row_d)

        # Attach store_order status/metadata to posted store_delivery tasks so
        # Poster's Posted Tasks tab opens Task In Progress immediately once Store accepts.
        try:
            posted_ids = [r['id'] for r in posted if r.get('id') is not None]
            if posted_ids:
                placeholders = ','.join([PH] * len(posted_ids))
                cursor.execute(f'''
                    SELECT so.task_id, so.id AS store_order_id, so.status AS store_order_status,
                           so.accepted_at, so.packed_at, so.reached_store_at,
                           so.otp_verified_at, so.picked_up_at,
                           ps.store_name, ps.address AS store_address
                    FROM store_orders so
                    LEFT JOIN partner_stores ps ON ps.id = so.store_id
                    WHERE so.task_id IN ({placeholders})
                ''', tuple(posted_ids))
                so_by_task = {}
                for sor in cursor.fetchall():
                    sod = dict_from_row(sor)
                    so_by_task[sod['task_id']] = sod
                for row in posted:
                    sod = so_by_task.get(row.get('id'))
                    if sod:
                        row['store_order_id'] = sod.get('store_order_id')
                        row['store_order'] = {
                            'id': sod.get('store_order_id'),
                            'status': sod.get('store_order_status'),
                            'store_name': sod.get('store_name'),
                            'store_address': sod.get('store_address'),
                            'accepted_at': sod.get('accepted_at').isoformat() if hasattr(sod.get('accepted_at'), 'isoformat') else sod.get('accepted_at'),
                            'packed_at': sod.get('packed_at').isoformat() if hasattr(sod.get('packed_at'), 'isoformat') else sod.get('packed_at'),
                            'reached_store_at': sod.get('reached_store_at').isoformat() if hasattr(sod.get('reached_store_at'), 'isoformat') else sod.get('reached_store_at'),
                            'otp_verified_at': sod.get('otp_verified_at').isoformat() if hasattr(sod.get('otp_verified_at'), 'isoformat') else sod.get('otp_verified_at'),
                            'picked_up_at': sod.get('picked_up_at').isoformat() if hasattr(sod.get('picked_up_at'), 'isoformat') else sod.get('picked_up_at'),
                        }
        except Exception as _so_e:
            print(f'[/api/user/tasks] store_order attach note: {_so_e}')

        try:
            _posted_ids_meta = [r['id'] for r in posted if r.get('id') is not None]
            _user_app_meta = _get_applicants_meta(cursor, _posted_ids_meta, request.user_id)
            for _pr in posted:
                _cnt, _ha = _user_app_meta.get(str(_pr.get('id')), (0, False))
                _pr['applicants_count'] = _cnt
                _pr['has_applied'] = _ha
        except Exception:
            pass

        # Accepted tasks — active only for helper; exclude fully finished and cancelled tasks.
        cursor.execute(f'''
            SELECT t.*, u.name as poster_name, u.phone as poster_phone,
                   u.email as poster_email, u.id as poster_user_id,
                   u.rating as poster_rating
            FROM tasks t
            LEFT JOIN users u ON t.posted_by = u.id
            WHERE t.accepted_by = {PH}
              AND t.status IN ('accepted', 'in_progress', 'completed', 'verify_pending', 'payment_released')
              AND t.status NOT IN ('done', 'paid', 'finished', 'verified', 'cancelled', 'poster_cancelled', 'rejected', 'expired')
              AND (t.helper_final_completed_at IS NULL OR t.status != 'completed')
            ORDER BY t.accepted_at DESC
        ''', (request.user_id,))
        accepted = [dict_from_row(t) for t in cursor.fetchall()]

        # Completed tasks — includes BOTH poster's completed tasks and helper's completed tasks.
        cursor.execute(f'''
            SELECT t.*,
                   u.name as poster_name, u.phone as poster_phone,
                   u.email as poster_email, u.id as poster_user_id,
                   u.rating as poster_rating,
                   h.name as helper_name, h.phone as helper_phone,
                   h.email as helper_email, h.id as helper_user_id,
                   h.rating as helper_rating
            FROM tasks t
            LEFT JOIN users u ON t.posted_by = u.id
            LEFT JOIN users h ON t.accepted_by = h.id
            WHERE (t.posted_by = {PH} OR t.accepted_by = {PH})
              AND (
                t.status IN ('done', 'paid', 'finished', 'verified')
                OR (t.status = 'completed' AND (t.helper_final_completed_at IS NOT NULL OR t.paid_at IS NOT NULL OR t.payment_released_at IS NOT NULL))
                OR (t.posted_by = {PH} AND t.status = 'payment_released')
              )
              AND t.status NOT IN ('removed', 'flagged', 'suspicious', 'cancelled', 'poster_cancelled', 'rejected', 'expired')
        ''', (request.user_id, request.user_id, request.user_id))
        completed = [dict_from_row(t) for t in cursor.fetchall()]

        for row in completed:
            # Anchor 48h timer to the latest final completion milestone:
            # helper_final_completed_at > paid_at > payment_released_at > completed_at > posted_at
            final_ts = (
                row.get('helper_final_completed_at') or
                row.get('paid_at') or
                row.get('payment_released_at') or
                row.get('completed_at') or
                row.get('verified_at') or
                row.get('posted_at')
            )
            row['completed_at'] = final_ts
            row['helper_final_completed_at'] = row.get('helper_final_completed_at') or final_ts

        completed.sort(
            key=lambda x: str(x.get('completed_at') or x.get('helper_final_completed_at') or x.get('paid_at') or x.get('posted_at') or ''),
            reverse=True
        )

        # Task IDs the current user has already rated (to mark UI as "rated")
        cursor.execute(f'SELECT task_id FROM helper_ratings WHERE rater_id = {PH}', (request.user_id,))
        rated_task_ids = [str(row['task_id'] if isinstance(row, dict) else row[0])
                          for row in cursor.fetchall()]

    # Never expose Poster's Stage-1 Shoot OTP to accepted partners or non-posters
    for row in accepted:
        row.pop('stage1_otp', None)
    for row in completed:
        if str(row.get('posted_by') or '') != str(request.user_id):
            row.pop('stage1_otp', None)

    return jsonify({
        'success': True,
        'postedTasks': posted,
        'acceptedTasks': accepted,
        'completedTasks': completed,
        'ratedTaskIds': rated_task_ids
    })


@app.route('/api/user/active-tracking', methods=['GET'])
@require_auth
def get_user_active_tracking():
    """Get user's tasks that are currently being tracked (active)"""
    with get_db() as (cursor, conn):
        # Get tasks where user is poster and task is accepted (being delivered)
        cursor.execute(f'''
            SELECT t.id, t.title, t.price, t.status, t.accepted_by,
                   u.name as helper_name
            FROM tasks t
            LEFT JOIN users u ON t.accepted_by = u.id
            WHERE t.posted_by = {PH} AND t.status = 'accepted'
            ORDER BY t.accepted_at DESC
        ''', (request.user_id,))
        posted_active = cursor.fetchall()
        
        # Get tasks where user is helper (they accepted the task)
        cursor.execute(f'''
            SELECT t.id, t.title, t.price, t.status, t.posted_by,
                   u.name as poster_name
            FROM tasks t
            LEFT JOIN users u ON t.posted_by = u.id
            WHERE t.accepted_by = {PH} AND t.status = 'accepted'
            ORDER BY t.accepted_at DESC
        ''', (request.user_id,))
        accepted_active = cursor.fetchall()
        
        tasks = []
        
        for t in posted_active:
            t = dict_from_row(t)
            tasks.append({
                'id': t['id'],
                'title': t['title'],
                'price': float(t['price']),
                'status': t['status'],
                'role': 'poster',
                'otherParty': t['helper_name']
            })
        
        for t in accepted_active:
            t = dict_from_row(t)
            tasks.append({
                'id': t['id'],
                'title': t['title'],
                'price': float(t['price']),
                'status': t['status'],
                'role': 'helper',
                'otherParty': t['poster_name']
            })
    
    return jsonify({
        'success': True,
        'tasks': tasks
    })


@app.route('/api/user/active-task', methods=['GET'])
@require_auth
def get_user_active_task():
    """Return the current user's active accepted task (as helper), if any.
    Used by the browse page to enforce the one-task-at-a-time rule."""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT id, title, price, category, accepted_at
                FROM tasks WHERE accepted_by = {PH} AND status = {PH}
                LIMIT 1
            ''', (request.user_id, 'accepted'))
            task = cursor.fetchone()
            if task:
                task = dict_from_row(task)
                return jsonify({
                    'success': True,
                    'hasActiveTask': True,
                    'task': {
                        'id': task['id'],
                        'title': task['title'],
                        'price': normalize_repair_visit_price(task['category'], task['price']),
                        'category': task['category'],
                        'acceptedAt': task['accepted_at']
                    }
                })
            return jsonify({'success': True, 'hasActiveTask': False, 'task': None})
    except Exception as e:
        print(f'❌ Error in get_user_active_task: {e}')
        return jsonify({'success': False, 'message': str(e)}), 500


# ========================================
# API ROUTES - LOCATION TRACKING
# ========================================

@app.route('/api/tracking/<int:task_id>', methods=['GET'])
@require_auth
def get_tracking_info(task_id):
    """Get tracking information for a task"""
    with get_db() as (cursor, conn):
        # Get task with user details
        cursor.execute(f'''
            SELECT t.*, 
                   poster.name as poster_name, poster.phone as poster_phone, poster.rating as poster_rating,
                   helper.name as helper_name, helper.phone as helper_phone, helper.rating as helper_rating
            FROM tasks t
            LEFT JOIN users poster ON t.posted_by = poster.id
            LEFT JOIN users helper ON t.accepted_by = helper.id
            WHERE t.id = {PH}
        ''', (task_id,))
        task = cursor.fetchone()
        
        if not task:
            return jsonify({'success': False, 'message': 'Task not found'}), 404
        
        task = dict_from_row(task)
        
        # Check if user is authorized (poster or helper)
        if task['posted_by'] != request.user_id and task['accepted_by'] != request.user_id:
            return jsonify({'success': False, 'message': 'Not authorized to track this task'}), 403
        
        # Get latest location of helper (location_tracking -> latest helper track -> users.last_lat/last_lng)
        helper_location = None
        if task['accepted_by']:
            cursor.execute(f'''
                SELECT latitude, longitude, accuracy, heading, speed, recorded_at
                FROM location_tracking
                WHERE task_id = {PH} AND user_id = {PH}
                ORDER BY is_active DESC, recorded_at DESC LIMIT 1
            ''', (task_id, task['accepted_by']))
            loc = cursor.fetchone()
            if not loc:
                cursor.execute(f'''
                    SELECT latitude, longitude, accuracy, heading, speed, recorded_at
                    FROM location_tracking
                    WHERE user_id = {PH}
                    ORDER BY recorded_at DESC LIMIT 1
                ''', (task['accepted_by'],))
                loc = cursor.fetchone()
            if loc:
                loc = dict_from_row(loc)
                rec_at = loc.get('recorded_at')
                if hasattr(rec_at, 'isoformat'):
                    rec_at = rec_at.isoformat()
                helper_location = {
                    'lat': float(loc['latitude']),
                    'lng': float(loc['longitude']),
                    'accuracy': float(loc['accuracy']) if loc.get('accuracy') is not None else None,
                    'heading': float(loc['heading']) if loc.get('heading') is not None else None,
                    'speed': float(loc['speed']) if loc.get('speed') is not None else None,
                    'timestamp': rec_at
                }
            else:
                try:
                    _ensure_user_location_columns()
                    cursor.execute(f'SELECT last_lat, last_lng FROM users WHERE id = {PH}', (task['accepted_by'],))
                    u_row = cursor.fetchone()
                    if u_row:
                        u_dict = dict_from_row(u_row)
                        if u_dict.get('last_lat') and u_dict.get('last_lng'):
                            helper_location = {
                                'lat': float(u_dict['last_lat']),
                                'lng': float(u_dict['last_lng']),
                                'accuracy': None,
                                'heading': None,
                                'speed': None,
                                'timestamp': datetime.datetime.now(datetime.timezone.utc).isoformat()
                            }
                except Exception:
                    pass
        
        # Build timeline
        timeline = []
        if task['posted_at']:
            timeline.append({
                'status': 'completed',
                'title': 'Task Posted',
                'time': task['posted_at'],
                'icon': 'fa-plus-circle'
            })
        if task['accepted_at']:
            timeline.append({
                'status': 'completed',
                'title': 'Task Accepted',
                'time': task['accepted_at'],
                'icon': 'fa-check'
            })
            timeline.append({
                'status': 'active' if task['status'] == 'accepted' else 'completed',
                'title': 'In Progress',
                'time': 'Now' if task['status'] == 'accepted' else task['completed_at'],
                'icon': 'fa-motorcycle'
            })
        if task['status'] == 'completed':
            timeline.append({
                'status': 'completed',
                'title': 'Completed',
                'time': task['completed_at'],
                'icon': 'fa-flag-checkered'
            })
        else:
            timeline.append({
                'status': 'pending',
                'title': 'Delivery',
                'time': 'Expected',
                'icon': 'fa-flag-checkered'
            })
        
        # Calculate ETA (simplified - in production use routing API)
        eta = "Calculating..."
        distance = "Calculating..."
        
        if helper_location and task['location_lat'] and task['location_lng']:
            import math
            # Haversine formula for distance
            R = 6371  # Earth's radius in km
            lat1, lon1 = math.radians(helper_location['lat']), math.radians(helper_location['lng'])
            lat2, lon2 = math.radians(float(task['location_lat'])), math.radians(float(task['location_lng']))
            dlat, dlon = lat2 - lat1, lon2 - lon1
            a = math.sin(dlat/2)**2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon/2)**2
            c = 2 * math.asin(math.sqrt(a))
            dist_km = R * c
            
            distance = f"{dist_km:.1f} km"
            # Assume average speed of 20 km/h in city
            eta_mins = int(dist_km / 20 * 60)
            eta = f"{eta_mins} mins" if eta_mins > 0 else "Arriving"
        
        tracking_data = {
            'taskId': task['id'],
            'title': task['title'],
            'status': task['status'],
            'pickup': {
                'address': task['location_address'] or 'Pickup Location',
                'lat': float(task['location_lat']) if task['location_lat'] else None,
                'lng': float(task['location_lng']) if task['location_lng'] else None
            },
            'destination': {
                'address': task.get('drop_location_address') or 'Delivery Location',
                'lat': float(task['drop_location_lat']) if task.get('drop_location_lat') else None,
                'lng': float(task['drop_location_lng']) if task.get('drop_location_lng') else None
            },
            'helper': {
                'id': task['accepted_by'],
                'name': task['helper_name'] or 'Waiting for helper',
                'phone': task['helper_phone'] or '',
                'rating': float(task['helper_rating']) if task['helper_rating'] else 5.0,
                'avatar': task['helper_name'][0].upper() if task['helper_name'] else '?'
            } if task['accepted_by'] else None,
            'poster': {
                'id': task['posted_by'],
                'name': task['poster_name'],
                'phone': task['poster_phone'] or '',
                'rating': float(task['poster_rating']) if task['poster_rating'] else 5.0
            },
            'helperId': task['accepted_by'],
            'posterId': task['posted_by'],
            'helperLocation': helper_location,
            'eta': eta,
            'distance': distance,
            'timeline': timeline,
            'price': float(task['price'])
        }
        
        return jsonify({
            'success': True,
            'tracking': tracking_data
        })


@app.route('/api/tracking/<int:task_id>/location', methods=['GET'])
@require_auth
def get_helper_location(task_id):
    """Get latest helper location for a task"""
    with get_db() as (cursor, conn):
        # Verify authorization
        cursor.execute(f'''
            SELECT posted_by, accepted_by, location_lat, location_lng, status 
            FROM tasks WHERE id = {PH}
        ''', (task_id,))
        task = cursor.fetchone()
        
        if not task:
            return jsonify({'success': False, 'message': 'Task not found'}), 404
        
        task = dict_from_row(task)
        
        if task['posted_by'] != request.user_id and task['accepted_by'] != request.user_id:
            return jsonify({'success': False, 'message': 'Not authorized'}), 403
        
        # Check if task is completed
        if task['status'] == 'completed':
            return jsonify({
                'success': True,
                'status': 'completed',
                'message': 'Task has been completed'
            })
        
        if not task['accepted_by']:
            return jsonify({
                'success': True,
                'status': 'waiting',
                'message': 'Waiting for helper to accept'
            })
        
        # Get latest location (active first -> latest helper track -> users.last_lat/last_lng)
        cursor.execute(f'''
            SELECT latitude, longitude, accuracy, heading, speed, recorded_at
            FROM location_tracking
            WHERE task_id = {PH} AND user_id = {PH}
            ORDER BY is_active DESC, recorded_at DESC LIMIT 1
        ''', (task_id, task['accepted_by']))
        loc = cursor.fetchone()
        if not loc:
            cursor.execute(f'''
                SELECT latitude, longitude, accuracy, heading, speed, recorded_at
                FROM location_tracking
                WHERE user_id = {PH}
                ORDER BY recorded_at DESC LIMIT 1
            ''', (task['accepted_by'],))
            loc = cursor.fetchone()

        if loc:
            loc = dict_from_row(loc)
        else:
            loc = None
            try:
                _ensure_user_location_columns()
                cursor.execute(f'SELECT last_lat, last_lng FROM users WHERE id = {PH}', (task['accepted_by'],))
                u_row = cursor.fetchone()
                if u_row:
                    u_dict = dict_from_row(u_row)
                    if u_dict.get('last_lat') and u_dict.get('last_lng'):
                        loc = {
                            'latitude': float(u_dict['last_lat']),
                            'longitude': float(u_dict['last_lng']),
                            'accuracy': None,
                            'heading': None,
                            'speed': None,
                            'recorded_at': datetime.datetime.now(datetime.timezone.utc).isoformat()
                        }
            except Exception:
                pass
        
        if not loc:
            return jsonify({
                'success': True,
                'status': 'no_location',
                'message': 'Helper location not available yet'
            })
        
        rec_at = loc.get('recorded_at')
        if hasattr(rec_at, 'isoformat'):
            rec_at = rec_at.isoformat()
        
        # Calculate ETA
        eta = "Calculating..."
        distance = "Calculating..."
        
        if task['location_lat'] and task['location_lng']:
            import math
            R = 6371
            lat1, lon1 = math.radians(float(loc['latitude'])), math.radians(float(loc['longitude']))
            lat2, lon2 = math.radians(float(task['location_lat'])), math.radians(float(task['location_lng']))
            dlat, dlon = lat2 - lat1, lon2 - lon1
            a = math.sin(dlat/2)**2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon/2)**2
            c = 2 * math.asin(math.sqrt(min(1.0, max(0.0, a))))
            dist_km = R * c
            
            distance = f"{dist_km:.1f} km"
            eta_mins = int(dist_km / 20 * 60)
            eta = f"{eta_mins} mins" if eta_mins > 0 else "Arriving"
        
        return jsonify({
            'success': True,
            'location': {
                'lat': float(loc['latitude']),
                'lng': float(loc['longitude']),
                'accuracy': float(loc['accuracy']) if loc.get('accuracy') is not None else None,
                'heading': float(loc['heading']) if loc.get('heading') is not None else None,
                'speed': float(loc['speed']) if loc.get('speed') is not None else None,
                'timestamp': rec_at
            },
            'eta': eta,
            'distance': distance
        })


@app.route('/api/tracking/update-location', methods=['POST'])
@require_auth
def update_location():
    """Update user's current location for tracking (accepts nested or flat lat/lng)."""
    import math as _m
    data = request.get_json(silent=True) or {}

    raw_task_id = data.get('taskId') or data.get('task_id')
    if not raw_task_id:
        return jsonify({'success': False, 'message': 'Task ID required'}), 400
    try:
        task_id = int(raw_task_id)
    except (TypeError, ValueError):
        return jsonify({'success': False, 'message': 'Invalid task ID'}), 400

    location = data.get('location') if isinstance(data.get('location'), dict) else {}
    lat_val = location.get('lat', location.get('latitude', data.get('latitude', data.get('lat'))))
    lng_val = location.get('lng', location.get('longitude', data.get('longitude', data.get('lng'))))

    try:
        lat_f = float(lat_val)
        lng_f = float(lng_val)
        if not (_m.isfinite(lat_f) and _m.isfinite(lng_f)) or (lat_f == 0 and lng_f == 0):
            raise ValueError('zero/nan coords')
    except (TypeError, ValueError):
        return jsonify({'success': False, 'message': 'Valid location required'}), 400

    def _safe_dec(val, max_abs):
        try:
            f = float(val)
            if not _m.isfinite(f):
                return None
            return round(max(-max_abs, min(max_abs, f)), 2)
        except (TypeError, ValueError):
            return None

    acc_val = _safe_dec(location.get('accuracy', data.get('accuracy')), 999999.0)
    hdg_val = _safe_dec(location.get('heading', data.get('heading')), 360.0)
    spd_val = _safe_dec(location.get('speed', data.get('speed')), 999.0)

    with get_db() as (cursor, conn):
        # Verify user is part of this task
        cursor.execute(f'''
            SELECT posted_by, accepted_by FROM tasks WHERE id = {PH}
        ''', (task_id,))
        task = cursor.fetchone()
        
        if not task:
            return jsonify({'success': False, 'message': 'Task not found'}), 404
        
        task = dict_from_row(task)
        
        if str(task['posted_by']) != str(request.user_id) and str(task['accepted_by']) != str(request.user_id):
            return jsonify({'success': False, 'message': 'Not authorized'}), 403
        
        # Determine user type
        user_type = 'poster' if str(task['posted_by']) == str(request.user_id) else 'helper'
        
        # Deactivate old locations
        cursor.execute(f'''
            UPDATE location_tracking 
            SET is_active = {PH}
            WHERE task_id = {PH} AND user_id = {PH}
        ''', (False if config.USE_POSTGRES else 0, task_id, request.user_id))
        
        # Insert new location
        recorded_at = datetime.datetime.now(datetime.timezone.utc).isoformat()
        cursor.execute(f'''
            INSERT INTO location_tracking 
            (task_id, user_id, user_type, latitude, longitude, accuracy, heading, speed, recorded_at, is_active)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (
            task_id,
            request.user_id,
            user_type,
            round(lat_f, 7),
            round(lng_f, 7),
            acc_val,
            hdg_val,
            spd_val,
            recorded_at,
            True if config.USE_POSTGRES else 1
        ))
        try:
            _ensure_user_location_columns()
            cursor.execute(
                f'UPDATE users SET last_lat = {PH}, last_lng = {PH} WHERE id = {PH}',
                (round(lat_f, 7), round(lng_f, 7), request.user_id)
            )
        except Exception:
            pass

        # Enforce 30-day DPDP retention limit on historical GPS tracking logs
        try:
            cutoff_30d = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=30)).isoformat()
            cursor.execute(
                f'DELETE FROM location_tracking WHERE recorded_at < {PH}',
                (cutoff_30d,)
            )
        except Exception:
            pass
    
    return jsonify({
        'success': True,
        'message': 'Location updated'
    })


@app.route('/api/tracking/history/<int:task_id>', methods=['GET'])
@require_auth
def get_location_history(task_id):
    """Get location history for a task (for route replay)"""
    with get_db() as (cursor, conn):
        # Verify authorization
        cursor.execute(f'''
            SELECT posted_by, accepted_by FROM tasks WHERE id = {PH}
        ''', (task_id,))
        task = cursor.fetchone()
        
        if not task:
            return jsonify({'success': False, 'message': 'Task not found'}), 404
        
        task = dict_from_row(task)
        
        if task['posted_by'] != request.user_id and task['accepted_by'] != request.user_id:
            return jsonify({'success': False, 'message': 'Not authorized'}), 403
        
        # Get all locations for the helper
        cursor.execute(f'''
            SELECT latitude, longitude, recorded_at, speed
            FROM location_tracking
            WHERE task_id = {PH} AND user_type = 'helper'
            ORDER BY recorded_at ASC
        ''', (task_id,))
        
        locations = []
        for row in cursor.fetchall():
            row = dict_from_row(row)
            locations.append({
                'lat': float(row['latitude']),
                'lng': float(row['longitude']),
                'timestamp': row['recorded_at'],
                'speed': float(row['speed']) if row['speed'] else None
            })
        
        return jsonify({
            'success': True,
            'history': locations
        })


@app.route('/api/tracking/stop/<int:task_id>', methods=['POST'])
@require_auth
def stop_tracking(task_id):
    """Stop location tracking for a task"""
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            UPDATE location_tracking 
            SET is_active = {PH}
            WHERE task_id = {PH} AND user_id = {PH}
        ''', (False if config.USE_POSTGRES else 0, task_id, request.user_id))
    
    return jsonify({
        'success': True,
        'message': 'Tracking stopped'
    })


# ========================================
# COMMISSION SYSTEM
# ========================================

# Commission configuration
COMMISSION_PERCENTAGE = 12  # 12% platform fee on helper earnings
def calculate_commission(amount):
    """Calculate commission on task amount"""
    return (amount * COMMISSION_PERCENTAGE) / 100

def clear_debt_suspension_if_needed(user_id, cursor):
    """Clear debt suspension if wallet balance is back to >= 0"""
    try:
        cursor.execute(f'SELECT balance FROM wallets WHERE user_id = {PH}', (user_id,))
        wallet = cursor.fetchone()
        if not wallet:
            return False
        balance = float(wallet[0]) if isinstance(wallet[0], (int, float)) else float(wallet['balance'])
        if balance >= 0:
            cursor.execute(f'''
                UPDATE users SET is_suspended = {PH}, suspension_reason = NULL, suspended_at = NULL
                WHERE id = {PH} AND is_suspended = {PH}
            ''', (False, user_id, True))
            print(f"✅ Debt suspension cleared for user {user_id}. Balance: ₹{balance:.2f}")
            return True
        return False
    except Exception as e:
        print(f"❌ Error clearing suspension: {e}")
        return False

# ========================================

_WALLET_SCHEMA_READY = False
_WALLET_SCHEMA_LOCK = threading.Lock()


def _ensure_wallet_role_schema():
    """Ensure wallets.wallet_role and composite unique index exist (idempotent)."""
    global _WALLET_SCHEMA_READY
    if _WALLET_SCHEMA_READY:
        return True
    with _WALLET_SCHEMA_LOCK:
        if _WALLET_SCHEMA_READY:
            return True
        try:
            with get_db() as (cursor, conn):
                try:
                    cursor.execute(
                        """
                        SELECT con.conname
                        FROM pg_constraint con
                        JOIN pg_class rel ON rel.oid = con.conrelid
                        JOIN pg_namespace nsp ON nsp.oid = rel.relnamespace
                        WHERE nsp.nspname = 'public'
                          AND rel.relname = 'wallets'
                          AND con.contype = 'u'
                          AND array_length(con.conkey, 1) = 1
                          AND EXISTS (
                              SELECT 1 FROM pg_attribute att
                              WHERE att.attrelid = rel.oid
                                AND att.attnum = con.conkey[1]
                                AND att.attname = 'user_id'
                          )
                        """
                    )
                    for row in list(cursor.fetchall() or []):
                        cname = row[0] if not isinstance(row, dict) else row.get('conname')
                        if cname:
                            cursor.execute(f'ALTER TABLE wallets DROP CONSTRAINT IF EXISTS "{cname}"')
                    conn.commit()
                except Exception:
                    conn.rollback()

                for stmt in (
                    "ALTER TABLE wallets ADD COLUMN IF NOT EXISTS wallet_role VARCHAR(20) NOT NULL DEFAULT 'poster'",
                    "ALTER TABLE wallets DROP CONSTRAINT IF EXISTS wallets_user_id_key",
                    "DROP INDEX IF EXISTS wallets_user_id_key",
                    "CREATE UNIQUE INDEX IF NOT EXISTS idx_wallets_user_role ON wallets(user_id, wallet_role)",
                ):
                    try:
                        cursor.execute(stmt)
                        conn.commit()
                    except Exception:
                        conn.rollback()
            _WALLET_SCHEMA_READY = True
            return True
        except Exception as _w_mig_err:
            print(f"⚠️  [Wallet] On-demand wallet_role migration warning: {_w_mig_err}")
            return False


def _resolve_wallet_role_for_request(explicit_role=None, allow_cross_role_for_partner=False):
    """Resolve role-scoped wallet role ('poster' | 'partner' | 'store') for current request."""
    app_type = getattr(request, 'app_type', 'poster') if request else 'poster'
    req_role = str(
        explicit_role
        or (request.args.get('role') if request and request.args else '')
        or ''
    ).strip().lower()
    if app_type == 'partner':
        allowed = ('partner', 'store', 'poster') if allow_cross_role_for_partner else ('partner', 'store')
        return req_role if req_role in allowed else 'partner'
    return 'poster'


def _carry_over_legacy_partner_earnings(user_id, partner_wallet):
    """If a pre-split account has untouched Partner wallet and earned Helper balance in 'poster',
    carry over min(poster.balance, poster.total_earned) into 'partner' once cleanly."""
    if not partner_wallet or str(user_id) == '1':
        return partner_wallet
    if (
        float(partner_wallet.get('balance') or 0) != 0
        or float(partner_wallet.get('total_added') or 0) != 0
        or float(partner_wallet.get('total_spent') or 0) != 0
        or float(partner_wallet.get('total_earned') or 0) != 0
        or float(partner_wallet.get('total_cashback') or 0) != 0
    ):
        return partner_wallet
    partner_id = partner_wallet.get('id')
    if partner_id is None:
        return partner_wallet
    try:
        with get_db() as (cursor, conn):
            cursor.execute(
                f'SELECT COUNT(*) AS cnt FROM wallet_transactions WHERE wallet_id = {PH}',
                (partner_id,),
            )
            cnt_row = cursor.fetchone()
            tx_count = int((dict_from_row(cnt_row) or {}).get('cnt') or 0)
            if tx_count > 0:
                return partner_wallet

            cursor.execute(
                f'SELECT * FROM wallets WHERE user_id = {PH} AND wallet_role = {PH}',
                (str(user_id), 'poster'),
            )
            poster_row = cursor.fetchone()
            if not poster_row:
                return partner_wallet
            poster = dict_from_row(poster_row)
            poster_bal = float(poster.get('balance') or 0)
            poster_earned = float(poster.get('total_earned') or 0)
            carry = round(min(poster_bal, poster_earned), 2)
            if carry <= 0:
                return partner_wallet

            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            new_poster_bal = round(poster_bal - carry, 2)
            new_partner_bal = round(carry, 2)
            cursor.execute(
                f'''
                UPDATE wallets
                SET balance = {PH}, total_earned = GREATEST(0, total_earned - {PH}), updated_at = {PH}
                WHERE id = {PH} AND balance >= {PH}
                ''',
                (new_poster_bal, carry, now, poster.get('id'), carry),
            )
            if cursor.rowcount == 0:
                conn.rollback()
                return partner_wallet

            cursor.execute(
                f'''
                UPDATE wallets
                SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH}
                WHERE id = {PH}
                ''',
                (new_partner_bal, carry, now, partner_id),
            )
            cursor.execute(
                f'''
                INSERT INTO wallet_transactions
                (wallet_id, user_id, type, amount, balance_after, description, reference_id, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''',
                (
                    poster.get('id'), str(user_id), 'transfer_out', carry, new_poster_bal,
                    'Moved prior partner earnings to Partner Wallet',
                    f'legacy-partner-carryover-{user_id}', now,
                ),
            )
            cursor.execute(
                f'''
                INSERT INTO wallet_transactions
                (wallet_id, user_id, type, amount, balance_after, description, reference_id, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''',
                (
                    partner_id, str(user_id), 'transfer_in', carry, new_partner_bal,
                    'Carried over prior partner earnings',
                    f'legacy-partner-carryover-{user_id}', now,
                ),
            )
            conn.commit()
            cursor.execute(f'SELECT * FROM wallets WHERE id = {PH}', (partner_id,))
            refreshed = cursor.fetchone()
            return dict_from_row(refreshed) if refreshed else partner_wallet
    except Exception as _carry_err:
        print(f"⚠️  [Wallet] Legacy partner carryover skipped: {_carry_err}")
        return partner_wallet


def _get_linked_wallet_balances(user_id):
    """Return all role-scoped balances for the user so existing funds across roles stay visible."""
    balances = {'poster': 0.0, 'partner': 0.0, 'store': 0.0}
    try:
        with get_db() as (cursor, conn):
            cursor.execute(
                f'SELECT wallet_role, balance FROM wallets WHERE user_id = {PH}',
                (str(user_id),),
            )
            for row in cursor.fetchall() or []:
                r = dict_from_row(row)
                role_key = str(r.get('wallet_role') or 'poster').strip().lower()
                if role_key in balances:
                    balances[role_key] = round(float(r.get('balance') or 0), 2)
    except Exception:
        try:
            with get_db() as (cursor, conn):
                cursor.execute(
                    f'SELECT balance FROM wallets WHERE user_id = {PH} ORDER BY id ASC LIMIT 1',
                    (str(user_id),),
                )
                row = cursor.fetchone()
                if row:
                    balances['poster'] = round(float(dict_from_row(row).get('balance') or 0), 2)
        except Exception:
            pass
    balances['totalAccountBalance'] = round(
        balances['poster'] + balances['partner'] + balances['store'], 2
    )
    return balances


def _get_or_create_legacy_wallet(user_id, role):
    """Fallback query/insert when legacy DB lacks wallet_role column or composite index."""
    with get_db() as (cursor, conn):
        cursor.execute(
            f'SELECT * FROM wallets WHERE user_id = {PH} ORDER BY id ASC LIMIT 1',
            (str(user_id),),
        )
        wallet = cursor.fetchone()
        if not wallet:
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(
                f'''
                INSERT INTO wallets (user_id, balance, total_added, total_spent, total_earned, total_cashback, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ON CONFLICT DO NOTHING
                ''',
                (str(user_id), 0, 0, 0, 0, 0, now),
            )
            conn.commit()
            cursor.execute(
                f'SELECT * FROM wallets WHERE user_id = {PH} ORDER BY id ASC LIMIT 1',
                (str(user_id),),
            )
            wallet = cursor.fetchone()
        wallet_dict = dict_from_row(wallet) if wallet else {
            'id': None,
            'user_id': str(user_id),
            'balance': 0,
            'total_added': 0,
            'total_spent': 0,
            'total_earned': 0,
            'total_cashback': 0,
        }
        wallet_dict.setdefault('wallet_role', role)
        return wallet_dict


def get_or_create_wallet(user_id, wallet_role='poster'):
    """Get user role-scoped wallet ('poster' | 'partner' | 'store') or create if missing."""
    role = str(wallet_role or 'poster').strip().lower()
    if role not in ('poster', 'partner', 'store'):
        role = 'poster'

    for attempt in range(2):
        try:
            with get_db() as (cursor, conn):
                cursor.execute(
                    f'SELECT * FROM wallets WHERE user_id = {PH} AND wallet_role = {PH}',
                    (str(user_id), role),
                )
                wallet = cursor.fetchone()

                if not wallet:
                    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                    cursor.execute(f'''
                        INSERT INTO wallets (user_id, wallet_role, balance, total_added, total_spent, total_earned, total_cashback, created_at)
                        VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                        ON CONFLICT (user_id, wallet_role) DO NOTHING
                    ''', (str(user_id), role, 0, 0, 0, 0, 0, now))
                    conn.commit()
                    cursor.execute(
                        f'SELECT * FROM wallets WHERE user_id = {PH} AND wallet_role = {PH}',
                        (str(user_id), role),
                    )
                    wallet = cursor.fetchone()

                # If an INSERT hit an older single-column unique constraint on user_id
                # before migration completed, fetch existing user row cleanly.
                if not wallet:
                    return _get_or_create_legacy_wallet(user_id, role)

                wallet_dict = dict_from_row(wallet)
                if role == 'partner':
                    wallet_dict = _carry_over_legacy_partner_earnings(user_id, wallet_dict)
                return wallet_dict
        except Exception as e:
            err = str(e).lower()
            is_schema_lag = any(
                k in err
                for k in (
                    'wallet_role',
                    'does not exist',
                    'undefined column',
                    'no such column',
                    'no unique or exclusion constraint',
                    'on conflict',
                )
            )
            if is_schema_lag and attempt == 0:
                _ensure_wallet_role_schema()
                continue
            if is_schema_lag:
                return _get_or_create_legacy_wallet(user_id, role)
            raise


@app.route('/api/wallet', methods=['GET'])
@require_auth
def get_wallet():
    """Get role-scoped user wallet details (plus linked role balances on the account)."""
    wallet_role = _resolve_wallet_role_for_request(allow_cross_role_for_partner=True)
    wallet = get_or_create_wallet(request.user_id, wallet_role=wallet_role)
    wallet_id = wallet.get('id')
    linked_wallets = _get_linked_wallet_balances(request.user_id)

    transactions = []
    if wallet_id is not None:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT * FROM wallet_transactions 
                WHERE wallet_id = {PH}
                   OR (user_id = {PH} AND wallet_id IS NULL)
                ORDER BY created_at DESC 
                LIMIT 30
            ''', (wallet_id, str(request.user_id)))
            transactions = [dict_from_row(row) for row in cursor.fetchall()]

    return jsonify({
        'success': True,
        'walletRole': wallet_role,
        'wallet': {
            'balance': float(wallet.get('balance') or 0),
            'totalAdded': float(wallet.get('total_added') or 0),
            'totalSpent': float(wallet.get('total_spent') or 0),
            'totalEarned': float(wallet.get('total_earned') or 0),
            'totalCashback': float(wallet.get('total_cashback') or 0),
            'walletRole': wallet_role,
        },
        'linkedWallets': linked_wallets,
        'transactions': transactions
    })


@app.route('/api/wallet/transfer-role', methods=['POST'])
@require_auth
def transfer_between_user_wallets():
    """Atomically move balance between the same user's poster/partner/store wallets."""
    data = request.get_json(silent=True) or {}
    from_role = str(data.get('fromRole') or '').strip().lower()
    to_role = str(data.get('toRole') or '').strip().lower()
    valid_roles = ('poster', 'partner', 'store')
    if from_role not in valid_roles or to_role not in valid_roles or from_role == to_role:
        return jsonify({'success': False, 'message': 'Invalid wallet transfer roles'}), 400

    try:
        amount = round(float(data.get('amount') or 0), 2)
    except Exception:
        amount = 0.0
    if amount <= 0:
        return jsonify({'success': False, 'message': 'Transfer amount must be greater than ₹0'}), 400

    src_wallet = get_or_create_wallet(request.user_id, wallet_role=from_role)
    dst_wallet = get_or_create_wallet(request.user_id, wallet_role=to_role)
    if float(src_wallet.get('balance') or 0) < amount:
        return jsonify({
            'success': False,
            'message': f'Insufficient balance in {from_role} wallet',
        }), 400

    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    with get_db() as (cursor, conn):
        cursor.execute(
            f'''
            UPDATE wallets
            SET balance = balance - {PH}, updated_at = {PH}
            WHERE id = {PH} AND balance >= {PH}
            RETURNING balance
            ''',
            (amount, now, src_wallet.get('id'), amount),
        )
        src_row = cursor.fetchone()
        if not src_row:
            conn.rollback()
            return jsonify({'success': False, 'message': f'Insufficient balance in {from_role} wallet'}), 400
        src_after = float(dict_from_row(src_row).get('balance') or 0)

        cursor.execute(
            f'''
            UPDATE wallets
            SET balance = balance + {PH}, updated_at = {PH}
            WHERE id = {PH}
            RETURNING balance
            ''',
            (amount, now, dst_wallet.get('id')),
        )
        dst_row = cursor.fetchone()
        dst_after = float(dict_from_row(dst_row).get('balance') or 0) if dst_row else float(dst_wallet.get('balance') or 0) + amount

        cursor.execute(
            f'''
            INSERT INTO wallet_transactions
            (wallet_id, user_id, type, amount, balance_after, description, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''',
            (
                src_wallet.get('id'), str(request.user_id), 'transfer_out', amount, src_after,
                f'Transferred to {to_role.title()} Wallet', now,
            ),
        )
        cursor.execute(
            f'''
            INSERT INTO wallet_transactions
            (wallet_id, user_id, type, amount, balance_after, description, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''',
            (
                dst_wallet.get('id'), str(request.user_id), 'transfer_in', amount, dst_after,
                f'Transferred from {from_role.title()} Wallet', now,
            ),
        )
        conn.commit()

    return jsonify({
        'success': True,
        'message': f'₹{amount:.2f} moved to {to_role.title()} Wallet',
        'fromBalance': src_after,
        'toBalance': dst_after,
        'linkedWallets': _get_linked_wallet_balances(request.user_id),
    })


@app.route('/api/wallet/add-money', methods=['POST'])
@require_auth
def add_money_to_wallet():
    """Add money to wallet"""
    data = request.get_json()
    amount = float(data.get('amount', 0))
    payment_id = data.get('paymentId')
    
    if amount < 10:
        return jsonify({'success': False, 'message': 'Minimum amount is ₹10'}), 400
    
    # Calculate cashback (2% on amounts > 500)
    cashback = amount * 0.02 if amount >= 500 else 0
    total_credit = amount + cashback
    
    wallet_role = _resolve_wallet_role_for_request(data.get('role') if isinstance(data, dict) else None)
    wallet = get_or_create_wallet(request.user_id, wallet_role=wallet_role)
    old_balance = float(wallet['balance'])
    new_balance = old_balance + total_credit
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    wallet_id = wallet.get('id')
    
    # Calculate how much of this top-up covers negative (debt) balance
    debt_recovered = 0
    if old_balance < 0:
        debt_recovered = min(amount, abs(old_balance))
    
    with get_db() as (cursor, conn):
        # Update wallet
        cursor.execute(f'''
            UPDATE wallets 
            SET balance = {PH}, total_added = total_added + {PH}, total_cashback = total_cashback + {PH}
            WHERE id = {PH}
        ''', (new_balance, amount, cashback, wallet_id))
        
        # Add transaction record
        cursor.execute(f'''
            INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, reference_id, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (wallet_id, request.user_id, 'credit', amount, new_balance, 'Added money to wallet', payment_id, now))
        
        # Add cashback transaction if applicable
        if cashback > 0:
            cursor.execute(f'''
                INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (wallet_id, request.user_id, 'cashback', cashback, new_balance, f'2% cashback on ₹{amount}', now))
        
        # Credit debt recovery to company wallet as revenue
        if debt_recovered > 0:
            company_wallet = get_or_create_wallet('1')
            company_balance = float(company_wallet.get('balance', 0))
            company_new_balance = company_balance + debt_recovered
            
            cursor.execute(f'''
                UPDATE wallets
                SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH}
                WHERE id = {PH}
            ''', (company_new_balance, debt_recovered, now, company_wallet.get('id')))
            
            cursor.execute(f'''
                INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, reference_id, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (company_wallet.get('id'), '1', 'penalty', debt_recovered, company_new_balance,
                  f'Debt recovery from user {request.user_id} (topped up ₹{amount}, covered ₹{debt_recovered:.2f} debt)',
                  f'debt-recovery-{request.user_id}', now))
            
            print(f"💰 Debt recovery: ₹{debt_recovered:.2f} from user {request.user_id} credited to company wallet")
        
        conn.commit()
        
        # Auto-clear debt suspension if balance is back to >= 0
        if new_balance >= 0:
            clear_debt_suspension_if_needed(request.user_id, cursor)
    
    # Create wallet top-up notification
    try:
        import json
        cashback_msg = f' (includes ₹{cashback:.2f} cashback!)' if cashback > 0 else ''
        with get_db() as (cursor2, conn2):
            cursor2.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (request.user_id, 'wallet_topup',
                  'Wallet Topped Up! 💰',
                  f'₹{amount:.2f} has been added to your wallet{cashback_msg}. New balance: ₹{new_balance:.2f}',
                  'unread', json.dumps({'type': 'success', 'amount': amount, 'cashback': cashback}), now))
    except Exception as notif_err:
        print(f"⚠️ Failed to create topup notification: {notif_err}")

    # FCM push — notify user their wallet has been topped up
    try:
        cashback_msg_fcm = f' (includes ₹{cashback:.2f} cashback!)' if cashback > 0 else ''
        print(f'[FCM] Sending wallet_topup to user {request.user_id}')
        send_fcm_to_user(
            request.user_id,
            'Wallet Topped Up! 💰',
            f'₹{amount:.2f} added to your wallet{cashback_msg_fcm}. New balance: ₹{new_balance:.2f}',
            data={'type': 'wallet_topup', 'amount': str(amount), 'new_balance': str(new_balance)},
            channel='workmate4u_payment',
        )
    except Exception as _fcm_wallet_err:
        print(f'[FCM] ❌ wallet_topup FCM failed: {_fcm_wallet_err}')

    debt_cleared = new_balance >= 0
    return jsonify({
        'success': True,
        'message': f'₹{amount} added successfully' + (f' + ₹{cashback:.2f} cashback!' if cashback > 0 else ''),
        'newBalance': new_balance,
        'cashback': cashback,
        'debtSuspended': new_balance < 0,
        'debtCleared': debt_cleared
    })


@app.route('/api/wallet/pay', methods=['POST'])
@require_auth
def pay_from_wallet():
    """Pay for task from wallet"""
    data = request.get_json()
    amount = float(data.get('amount', 0))
    task_id = data.get('taskId')
    description = data.get('description', 'Task payment')
    
    wallet_role = _resolve_wallet_role_for_request(data.get('role') if isinstance(data, dict) else None)
    wallet = get_or_create_wallet(request.user_id, wallet_role=wallet_role)
    
    if float(wallet['balance']) < amount:
        return jsonify({'success': False, 'message': 'Insufficient wallet balance'}), 400
    
    new_balance = float(wallet['balance']) - amount
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            UPDATE wallets 
            SET balance = {PH}, total_spent = total_spent + {PH}, updated_at = {PH}
            WHERE id = {PH}
        ''', (new_balance, amount, now, wallet['id']))
        
        cursor.execute(f'''
            INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, task_id, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (wallet['id'], request.user_id, 'debit', amount, new_balance, description, task_id, now))
    
    return jsonify({
        'success': True,
        'message': f'₹{amount} paid successfully',
        'newBalance': new_balance
    })


@app.route('/api/wallet/penalty', methods=['POST'])
@require_auth
def deduct_penalty():
    """Deduct penalty from wallet — allows negative balance"""
    data = request.get_json()
    amount = float(data.get('amount', 0))
    task_id = data.get('taskId')
    description = data.get('description', 'Task release penalty')
    
    if amount <= 0:
        return jsonify({'success': False, 'message': 'Invalid penalty amount'}), 400
    
    wallet_role = _resolve_wallet_role_for_request(data.get('role') if isinstance(data, dict) else None)
    wallet = get_or_create_wallet(request.user_id, wallet_role=wallet_role)
    new_balance = float(wallet['balance']) - amount
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            UPDATE wallets 
            SET balance = {PH}, total_spent = total_spent + {PH}, updated_at = {PH}
            WHERE id = {PH}
        ''', (new_balance, amount, now, wallet['id']))
        
        cursor.execute(f'''
            INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, task_id, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (wallet['id'], request.user_id, 'penalty', amount, new_balance, description, task_id, now))
        
        # Revenue is NOT credited here — penalty may push balance negative.
        # Actual revenue is recorded when the user tops up their negative balance
        # (debt recovery in add_money_to_wallet).
        
        conn.commit()
    
    debt_suspended = new_balance < 0
    print(f"💸 Penalty ₹{amount} deducted from user {request.user_id}. New balance: ₹{new_balance:.2f}. Debt suspended: {debt_suspended}")
    
    return jsonify({
        'success': True,
        'message': f'₹{amount} penalty deducted',
        'newBalance': new_balance,
        'penalty': amount,
        'debtSuspended': debt_suspended,
        'debtAmount': abs(new_balance) if new_balance < 0 else 0
    })


@app.route('/api/wallet/earn', methods=['POST'])
@require_auth
def earn_to_wallet():
    """Add earnings to wallet (for helpers)"""
    data = request.get_json()
    amount = float(data.get('amount', 0))
    task_id = data.get('taskId')
    description = data.get('description', 'Task earnings')
    
    wallet_role = _resolve_wallet_role_for_request(data.get('role') if isinstance(data, dict) else None)
    wallet = get_or_create_wallet(request.user_id, wallet_role=wallet_role)
    new_balance = float(wallet['balance']) + amount
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            UPDATE wallets 
            SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH}
            WHERE id = {PH}
        ''', (new_balance, amount, now, wallet['id']))
        
        cursor.execute(f'''
            INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, task_id, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (wallet['id'], request.user_id, 'earning', amount, new_balance, description, task_id, now))
        
        # Auto-clear debt suspension if balance is back to >= 0
        if new_balance >= 0:
            clear_debt_suspension_if_needed(request.user_id, cursor)
    
    return jsonify({
        'success': True,
        'message': f'₹{amount} added to earnings',
        'newBalance': new_balance,
        'debtSuspended': new_balance < 0
    })


@app.route('/api/wallet/transactions', methods=['GET'])
@require_auth
def get_transactions():
    """Get wallet transaction history"""
    page = int(request.args.get('page', 1))
    limit = min(int(request.args.get('limit', 20)), 100)  # Cap at 100
    offset = (page - 1) * limit
    wallet_role = _resolve_wallet_role_for_request(allow_cross_role_for_partner=True)
    wallet = get_or_create_wallet(request.user_id, wallet_role=wallet_role)
    wallet_id = wallet.get('id')
    
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            SELECT * FROM wallet_transactions 
            WHERE (wallet_id = {PH} OR (user_id = {PH} AND wallet_id IS NULL))
            ORDER BY created_at DESC 
            LIMIT {PH} OFFSET {PH}
        ''', (wallet_id, str(request.user_id), limit, offset))
        transactions = [dict_from_row(row) for row in cursor.fetchall()]
        
        cursor.execute(
            f'SELECT COUNT(*) as count FROM wallet_transactions WHERE (wallet_id = {PH} OR (user_id = {PH} AND wallet_id IS NULL))',
            (wallet_id, str(request.user_id)),
        )
        total = dict_from_row(cursor.fetchone())['count']
    
    return jsonify({
        'success': True,
        'transactions': transactions,
        'total': total,
        'page': page,
        'pages': (total + limit - 1) // limit
    })


@app.route('/api/wallet/withdraw', methods=['POST'])
@require_auth
def request_withdrawal():
    """Process withdrawal from wallet to user's bank account"""
    data = request.get_json()
    amount = float(data.get('amount', 0))
    bank_name = data.get('bankName', '').strip()
    account_holder = data.get('accountHolder', '').strip()
    account_number = data.get('accountNumber', '').strip()
    ifsc_code = data.get('ifscCode', '').strip().upper()
    
    # Eligibility gate: KYC approved is mandatory. Phone verification is optional
    # (skipped while we evaluate SMS providers).
    user = get_user_by_id(request.user_id)
    if not user:
        return jsonify({'success': False, 'message': 'User not found'}), 404
    if (user.get('kyc_status') or 'none') not in ('approved', 'verified'):
        return jsonify({
            'success': False,
            'message': 'Complete KYC verification before withdrawing. Go to Profile → Identity Verification.',
            'requiresVerification': 'kyc',
            'kycStatus': user.get('kyc_status') or 'none'
        }), 403

    # Validation
    if amount < 100:
        return jsonify({'success': False, 'message': 'Minimum withdrawal amount is ₹100'}), 400
    
    if not all([bank_name, account_holder, account_number, ifsc_code]):
        return jsonify({'success': False, 'message': 'All bank details are required'}), 400
    
    if len(ifsc_code) != 11:
        return jsonify({'success': False, 'message': 'Invalid IFSC code (must be 11 characters)'}), 400
    
    # Validate account number (9-18 digits only)
    if not account_number.isdigit() or len(account_number) < 9 or len(account_number) > 18:
        return jsonify({'success': False, 'message': 'Invalid account number (must be 9-18 digits)'}), 400
    
    # Validate IFSC format: 4 letters + 0 + 6 alphanumeric
    import re
    if not re.match(r'^[A-Z]{4}0[A-Z0-9]{6}$', ifsc_code):
        return jsonify({'success': False, 'message': 'Invalid IFSC code format'}), 400
    
    # Check wallet balance
    wallet_role = _resolve_wallet_role_for_request(data.get('role') if isinstance(data, dict) else None)
    wallet = get_or_create_wallet(request.user_id, wallet_role=wallet_role)
    balance = float(wallet['balance'])
    if balance < amount:
        return jsonify({'success': False, 'message': f'Insufficient balance. Available: ₹{balance:.2f}'}), 400
    
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    masked_account = '****' + account_number[-4:]
    
    print(f"\n{'='*60}")
    print(f"💸 WITHDRAWAL REQUEST")
    print(f"   User: {request.user_id}")
    print(f"   Amount: ₹{amount:.2f}")
    print(f"   Bank: {bank_name}")
    print(f"   Account: {masked_account}")
    print(f"   IFSC: {ifsc_code}")
    print(f"   Balance: ₹{balance:.2f}")
    print('='*60)
    
    with get_db() as (cursor, conn):
        # Deduct from wallet
        new_balance = balance - amount
        cursor.execute(f'''
            UPDATE wallets 
            SET balance = {PH}, total_spent = total_spent + {PH}, updated_at = {PH}
            WHERE id = {PH}
        ''', (new_balance, amount, now, wallet['id']))
        
        # Store full account number for admin processing
        # Masked version shown to users in API responses
        cursor.execute(f'''
            INSERT INTO withdrawal_requests 
            (user_id, amount, bank_name, account_holder_name, account_number, ifsc_code, status, requested_at, created_at, updated_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            RETURNING id
        ''', (request.user_id, amount, bank_name, account_holder, account_number, ifsc_code, 'pending', now, now, now))
        withdrawal_row = cursor.fetchone()
        withdrawal_id = dict_from_row(withdrawal_row)['id'] if withdrawal_row else None
        
        # Add wallet transaction record
        cursor.execute(f'''
            INSERT INTO wallet_transactions 
            (wallet_id, user_id, type, amount, balance_after, description, reference_id, created_at, status)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (wallet['id'], request.user_id, 'withdrawal', amount, new_balance,
              f'Withdrawal to {bank_name} ({masked_account})',
              f'WD-{withdrawal_id}', now, 'pending'))
        
        conn.commit()
    
    # Create withdrawal notification
    try:
        import json
        with get_db() as (cursor2, conn2):
            cursor2.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (request.user_id, 'withdrawal_requested',
                  'Withdrawal Requested 🏦',
                  f'Your withdrawal of ₹{amount:.2f} to {bank_name} ({masked_account}) is being processed. It will be transferred within 24 hours.',
                  'unread', json.dumps({'type': 'info', 'amount': amount, 'withdrawalId': withdrawal_id}), now))
    except Exception as notif_err:
        print(f"⚠️ Failed to create withdrawal notification: {notif_err}")

    # Push notification confirming withdrawal request
    try:
        send_push_to_user(
            request.user_id,
            'Withdrawal Requested 🏦',
            f'₹{amount:.2f} will be transferred to your bank account within 24 hours.',
            '/wallet.html'
        )
    except Exception:
        pass
    try:
        send_fcm_to_user(
            request.user_id,
            'Withdrawal Requested 🏦',
            f'₹{amount:.2f} withdrawal submitted. Transfer within 24 hours.',
            data={'type': 'withdrawal_requested', 'amount': str(amount)},
            channel='workmate4u_payment',
        )
    except Exception as _fcm_wdl_req_err:
        print(f'[FCM] ❌ withdrawal_requested FCM failed: {_fcm_wdl_req_err}')

    print(f"   New balance: ₹{new_balance:.2f}")
    print(f"   Withdrawal ID: {withdrawal_id}")
    print(f"   Status: pending (admin will process)")
    print('='*60 + "\n")

    return jsonify({
        'success': True,
        'message': f'₹{amount:.2f} withdrawal request submitted! Amount will be transferred to your bank account within 24 hours.',
        'newBalance': new_balance,
        'withdrawalId': withdrawal_id
    })


@app.route('/api/wallet/withdrawals', methods=['GET'])
@require_auth
def get_withdrawals():
    """Get user's withdrawal history"""
    page = int(request.args.get('page', 1))
    limit = int(request.args.get('limit', 10))
    offset = (page - 1) * limit
    
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            SELECT * FROM withdrawal_requests 
            WHERE user_id = {PH} 
            ORDER BY created_at DESC 
            LIMIT {PH} OFFSET {PH}
        ''', (request.user_id, limit, offset))
        withdrawals = [dict_from_row(row) for row in cursor.fetchall()]
        
        # Mask account numbers in response for security
        for w in withdrawals:
            acct = w.get('account_number', '')
            if acct and len(acct) > 4 and not acct.startswith('****'):
                w['account_number'] = '****' + acct[-4:]
        
        cursor.execute(f'SELECT COUNT(*) as count FROM withdrawal_requests WHERE user_id = {PH}', (request.user_id,))
        total = dict_from_row(cursor.fetchone())['count']
    
    return jsonify({
        'success': True,
        'withdrawals': withdrawals,
        'total': total,
        'page': page,
        'pages': (total + limit - 1) // limit
    })


@app.route('/api/wallet/withdrawal/<int:withdrawal_id>/cancel', methods=['POST'])
@require_auth
def cancel_withdrawal(withdrawal_id):
    """Cancel a pending withdrawal request"""
    with get_db() as (cursor, conn):
        cursor.execute(f'SELECT * FROM withdrawal_requests WHERE id = {PH} AND user_id = {PH}', (withdrawal_id, request.user_id))
        withdrawal = dict_from_row(cursor.fetchone())
        
        if not withdrawal:
            return jsonify({'success': False, 'message': 'Withdrawal request not found'}), 404
        
        if withdrawal['status'] != 'pending':
            return jsonify({'success': False, 'message': f'Cannot cancel {withdrawal["status"]} withdrawal'}), 400
        
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        amount = float(withdrawal['amount'])
        
        # Refund to wallet
        wallet = get_or_create_wallet(request.user_id, wallet_role=_resolve_wallet_role_for_request())
        new_balance = float(wallet['balance']) + amount
        
        cursor.execute(f'''
            UPDATE wallets 
            SET balance = {PH}, updated_at = {PH}
            WHERE id = {PH}
        ''', (new_balance, now, wallet['id']))
        
        # Mark withdrawal as cancelled
        cursor.execute(f'''
            UPDATE withdrawal_requests 
            SET status = {PH}, updated_at = {PH}
            WHERE id = {PH}
        ''', ('cancelled', now, withdrawal_id))
        
        # Add refund transaction
        cursor.execute(f'''
            INSERT INTO wallet_transactions 
            (wallet_id, user_id, type, amount, balance_after, description, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (wallet['id'], request.user_id, 'refund', amount, new_balance, 'Withdrawal cancelled - refunded', now))
        
        conn.commit()
    
    return jsonify({
        'success': True,
        'message': f'Withdrawal cancelled. ₹{amount} refunded to wallet.',
        'newBalance': new_balance
    })


# ========================================
# ADMIN: PROCESS WITHDRAWAL (approve / reject)
# ========================================

@app.route('/api/admin/withdrawals', methods=['GET'])
@require_admin
def admin_list_withdrawals():
    """List withdrawal requests for admin panel."""
    status_filter = request.args.get('status', '').strip().lower()
    PH = get_placeholder()
    try:
        with get_db() as (cursor, conn):
            if status_filter:
                cursor.execute(
                    f"""SELECT wr.id, wr.user_id, wr.amount, wr.account_number, wr.ifsc_code,
                               wr.bank_name, wr.status, wr.created_at, wr.note,
                               u.name AS user_name, u.email
                        FROM withdrawal_requests wr
                        LEFT JOIN users u ON u.id = wr.user_id
                        WHERE wr.status = {PH}
                        ORDER BY wr.created_at DESC LIMIT 100""",
                    (status_filter,)
                )
            else:
                cursor.execute(
                    """SELECT wr.id, wr.user_id, wr.amount, wr.account_number, wr.ifsc_code,
                               wr.bank_name, wr.status, wr.created_at, wr.note,
                               u.name AS user_name, u.email
                        FROM withdrawal_requests wr
                        LEFT JOIN users u ON u.id = wr.user_id
                        ORDER BY wr.created_at DESC LIMIT 100"""
                )
            rows = cursor.fetchall()
            cols = [d[0] for d in cursor.description]
            withdrawals = [dict(zip(cols, r)) for r in rows]

            cursor.execute("SELECT COUNT(*) FROM withdrawal_requests WHERE status='pending'")
            pending_count = cursor.fetchone()[0]

        return jsonify({'success': True, 'withdrawals': withdrawals, 'pending_count': pending_count})
    except Exception as e:
        logger.error(f'admin_list_withdrawals error: {e}')
        return jsonify({'success': False, 'message': 'Failed to load withdrawals'}), 500


@app.route('/api/admin/withdrawal/process', methods=['POST'])
@require_admin
def admin_process_withdrawal():
    """Admin approves or rejects a user withdrawal request."""
    data = request.get_json() or {}
    withdrawal_id = data.get('withdrawal_id')
    action = (data.get('action') or '').strip().lower()   # 'approve' or 'reject'
    note = (data.get('note') or '').strip()

    if not withdrawal_id or action not in ('approve', 'reject'):
        return jsonify({'success': False, 'message': 'withdrawal_id and action (approve|reject) are required'}), 400

    now = datetime.datetime.now(datetime.timezone.utc).isoformat()

    with get_db() as (cursor, conn):
        cursor.execute(f'SELECT * FROM withdrawal_requests WHERE id = {PH}', (withdrawal_id,))
        wr = dict_from_row(cursor.fetchone())
        if not wr:
            return jsonify({'success': False, 'message': 'Withdrawal not found'}), 404
        if wr['status'] != 'pending':
            return jsonify({'success': False, 'message': f'Cannot process — status is already {wr["status"]}'}), 400

        user_id = str(wr['user_id'])
        amount = float(wr['amount'])

        if action == 'approve':
            new_status = 'completed'
            cursor.execute(f'''
                UPDATE withdrawal_requests SET status = {PH}, updated_at = {PH}, admin_note = {PH}
                WHERE id = {PH}
            ''', (new_status, now, note or 'Approved by admin', withdrawal_id))

            # Create notification
            cursor.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (user_id, 'payment_received',
                  '💰 Withdrawal Processed!',
                  f'Your withdrawal of ₹{amount:.0f} has been processed. It will reach your bank in 1–3 business days.',
                  'unread', now))

        else:  # reject
            new_status = 'rejected'
            # Refund amount back to wallet
            wallet = get_or_create_wallet(user_id)
            new_bal = float(wallet['balance']) + amount
            cursor.execute(f'UPDATE wallets SET balance = {PH}, updated_at = {PH} WHERE id = {PH}',
                           (new_bal, now, wallet['id']))
            cursor.execute(f'''
                INSERT INTO wallet_transactions
                (wallet_id, user_id, type, amount, balance_after, description, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (wallet['id'], user_id, 'refund', amount, new_bal,
                  f'Withdrawal rejected — refunded. {note}'.strip(), now))
            cursor.execute(f'''
                UPDATE withdrawal_requests SET status = {PH}, updated_at = {PH}, admin_note = {PH}
                WHERE id = {PH}
            ''', (new_status, now, note or 'Rejected by admin', withdrawal_id))

            # Create notification
            cursor.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (user_id, 'wallet_topup',
                  '↩ Withdrawal Rejected',
                  f'Your withdrawal of ₹{amount:.0f} was rejected and refunded to your wallet. {note}'.strip(),
                  'unread', now))

        log_admin_action(cursor, request.user_id, f'withdrawal_{action}', 'withdrawal_requests',
                         withdrawal_id, f'{action.capitalize()} ₹{amount} withdrawal. {note}'.strip(),
                         request.remote_addr)
        conn.commit()

    # Email + push notification (non-blocking)
    try:
        notify_withdrawal_processed_email(user_id, amount, new_status)
    except Exception as e:
        print(f'[withdrawal] email error: {e}')
    try:
        push_msg = (f'₹{amount:.0f} withdrawal processed — arriving in 1–3 days 🏦'
                    if action == 'approve'
                    else f'₹{amount:.0f} withdrawal rejected and refunded to wallet.')
        send_push_to_user(user_id, '💰 Withdrawal Update', push_msg, '/wallet.html')
    except Exception as e:
        print(f'[withdrawal] push error: {e}')
    try:
        _wdl_type = 'withdrawal_approved' if action == 'approve' else 'withdrawal_rejected'
        _wdl_title = '💰 Withdrawal Processed' if action == 'approve' else 'Withdrawal Rejected'
        send_fcm_to_user(
            user_id, _wdl_title, push_msg,
            data={'type': _wdl_type, 'amount': str(amount)},
            channel='workmate4u_payment',
        )
    except Exception as e:
        print(f'[FCM] withdrawal push error: {e}')

    return jsonify({'success': True, 'message': f'Withdrawal {action}d successfully', 'newStatus': new_status})

_chat_messages_ensured = False
_chat_columns_cache = None

def _get_chat_columns(cursor):
    global _chat_columns_cache
    if _chat_columns_cache is not None:
        return _chat_columns_cache
    try:
        cursor.execute("""
            SELECT column_name 
            FROM information_schema.columns 
            WHERE table_name = 'chat_messages'
        """)
        _chat_columns_cache = {
            (row['column_name'] if isinstance(row, dict) else row[0]).lower()
            for row in cursor.fetchall()
        }
    except Exception:
        _chat_columns_cache = {'id', 'task_id', 'user_id', 'sender_id', 'receiver_id', 'user_name', 'message', 'timestamp', 'created_at'}
    return _chat_columns_cache

def _ensure_chat_messages_table():
    """Ensure chat_messages table and all columns exist in PostgreSQL (one-time per process)."""
    global _chat_messages_ensured
    if _chat_messages_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            cursor.execute('''
                CREATE TABLE IF NOT EXISTS chat_messages (
                    id SERIAL PRIMARY KEY,
                    task_id INTEGER NOT NULL,
                    user_id VARCHAR(50),
                    sender_id VARCHAR(50),
                    receiver_id VARCHAR(50),
                    user_name VARCHAR(255),
                    message TEXT NOT NULL,
                    timestamp TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
                )
            ''')
            for col_sql in [
                'ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS user_name VARCHAR(255)',
                'ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS user_id VARCHAR(50)',
                'ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS sender_id VARCHAR(50)',
                'ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS receiver_id VARCHAR(50)',
                'ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS timestamp TIMESTAMP DEFAULT CURRENT_TIMESTAMP',
                'ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP',
                'ALTER TABLE chat_messages ALTER COLUMN sender_id DROP NOT NULL',
                'ALTER TABLE chat_messages ALTER COLUMN receiver_id DROP NOT NULL',
                'ALTER TABLE chat_messages ALTER COLUMN user_id DROP NOT NULL',
            ]:
                try:
                    cursor.execute(col_sql)
                except Exception:
                    pass

            try:
                cursor.execute('CREATE INDEX IF NOT EXISTS idx_chat_messages_task_id ON chat_messages(task_id)')
                cursor.execute('CREATE INDEX IF NOT EXISTS idx_chat_messages_timestamp ON chat_messages(timestamp)')
            except Exception:
                pass
        _chat_messages_ensured = True
        print("[Chat] chat_messages table and indexes verified ✅")
    except Exception as e:
        print(f"[Chat] ⚠️ _ensure_chat_messages_table error: {e}")


@app.route('/api/chat/<int:task_id>/messages', methods=['GET'])
@require_auth
def get_chat_messages(task_id):
    """Get chat messages for a task"""
    _ensure_chat_messages_table()
    try:
        uid = str(request.user_id)
        with get_db() as (cursor, conn):
            # Verify user is part of this task
            cursor.execute(f'SELECT id, title, posted_by, accepted_by FROM tasks WHERE id = {PH}', (task_id,))
            task = cursor.fetchone()
            
            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            
            task_dict = dict_from_row(task)
            posted_by = str(task_dict.get('posted_by') or '')
            accepted_by = str(task_dict.get('accepted_by') or '')
            
            # Check authorization (poster, accepted helper, or match by phone)
            is_participant = (uid == posted_by or uid == accepted_by)
            if not is_participant:
                try:
                    cursor.execute(f'SELECT phone FROM users WHERE id::text = {PH}', (uid,))
                    curr_user = dict_from_row(cursor.fetchone())
                    if curr_user and curr_user.get('phone'):
                        u_phone = curr_user['phone'].strip()
                        cursor.execute(f'''
                            SELECT u.phone as p_phone, h.phone as h_phone 
                            FROM tasks t 
                            LEFT JOIN users u ON u.id = t.posted_by 
                            LEFT JOIN users h ON h.id = t.accepted_by 
                            WHERE t.id = {PH}
                        ''', (task_id,))
                        phones_row = dict_from_row(cursor.fetchone())
                        if phones_row and u_phone in [str(phones_row.get('p_phone') or ''), str(phones_row.get('h_phone') or '')]:
                            is_participant = True
                except Exception:
                    pass

            if not is_participant:
                return jsonify({'success': False, 'message': 'Unauthorized: You are not a participant in this task'}), 403
            
            # Dynamic read based on actual columns (cached)
            col_set = _get_chat_columns(cursor)

            user_id_expr = "COALESCE(user_id, sender_id, '') as user_id" if ('user_id' in col_set or 'sender_id' in col_set) else "'' as user_id"
            user_name_expr = "COALESCE(user_name, 'User') as user_name" if 'user_name' in col_set else "'User' as user_name"
            if 'timestamp' in col_set and 'created_at' in col_set:
                time_expr = "COALESCE(timestamp, created_at) as timestamp"
            elif 'timestamp' in col_set:
                time_expr = "timestamp"
            elif 'created_at' in col_set:
                time_expr = "created_at as timestamp"
            elif 'sent_at' in col_set:
                time_expr = "sent_at as timestamp"
            else:
                time_expr = "CURRENT_TIMESTAMP as timestamp"

            order_col = 'timestamp' if 'timestamp' in col_set else ('created_at' if 'created_at' in col_set else 'id')

            cursor.execute(f'''
                SELECT id, task_id, 
                       {user_id_expr}, 
                       {user_name_expr}, 
                       message, {time_expr}
                FROM chat_messages
                WHERE task_id = {PH}
                ORDER BY {order_col} ASC
            ''', (task_id,))
            messages = [dict_from_row(row) for row in cursor.fetchall()]
        
        return jsonify({
            'success': True,
            'messages': messages
        })
    except Exception as e:
        print(f'[Chat] Error fetching messages for task {task_id}: {e}')
        return jsonify({'success': False, 'message': f'Failed to fetch messages: {str(e)}'}), 500


@app.route('/api/chat/<int:task_id>/send', methods=['POST'])
@require_auth
@rate_limit('60 per minute')
def send_chat_message(task_id):
    """Send a chat message (REST fallback for Socket.IO)"""
    _ensure_chat_messages_table()
    try:
        data = request.get_json(silent=True) or {}
        message = data.get('message', '').strip()
        
        if not message:
            return jsonify({'success': False, 'message': 'Message cannot be empty'}), 400
        
        if len(message) > 5000:
            return jsonify({'success': False, 'message': 'Message too long (max 5000 chars)'}), 400
        
        uid = str(request.user_id)
        recipient_id = None
        user_name = 'User'
        notif_title = ''
        notif_body = ''
        now_dt = datetime.datetime.now(datetime.timezone.utc)
        timestamp_iso = now_dt.isoformat()

        with get_db() as (cursor, conn):
            # Verify user is part of this task
            cursor.execute(f'SELECT id, title, posted_by, accepted_by FROM tasks WHERE id = {PH}', (task_id,))
            task = cursor.fetchone()
            
            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            
            task_dict = dict_from_row(task)
            posted_by = str(task_dict.get('posted_by') or '').strip()
            accepted_by = str(task_dict.get('accepted_by') or '').strip()
            
            # Authorize: user is poster, accepted helper, or matched by phone
            is_participant = (uid == posted_by or uid == accepted_by)
            if not is_participant:
                try:
                    cursor.execute(f'SELECT phone FROM users WHERE id::text = {PH}', (uid,))
                    curr_user = dict_from_row(cursor.fetchone())
                    if curr_user and curr_user.get('phone'):
                        u_phone = curr_user['phone'].strip()
                        cursor.execute(f'''
                            SELECT u.phone as p_phone, h.phone as h_phone 
                            FROM tasks t 
                            LEFT JOIN users u ON u.id = t.posted_by 
                            LEFT JOIN users h ON h.id = t.accepted_by 
                            WHERE t.id = {PH}
                        ''', (task_id,))
                        phones_row = dict_from_row(cursor.fetchone())
                        if phones_row and u_phone in [str(phones_row.get('p_phone') or ''), str(phones_row.get('h_phone') or '')]:
                            is_participant = True
                except Exception:
                    pass

            if not is_participant:
                return jsonify({'success': False, 'message': 'Unauthorized: You are not a participant in this task'}), 403
            
            # Get user info
            user_name = data.get('userName') or data.get('senderName')
            if not user_name or user_name == 'User':
                cursor.execute(f'SELECT id, name FROM users WHERE id::text = {PH}', (uid,))
                user_row = cursor.fetchone()
                user_name = (dict_from_row(user_row) or {}).get('name') if user_row else 'User'
            if not user_name:
                user_name = 'User'

            if uid == posted_by:
                recipient_id = accepted_by if accepted_by else None
            elif accepted_by and uid == accepted_by:
                recipient_id = posted_by if posted_by else None
            else:
                if posted_by and uid != posted_by:
                    recipient_id = posted_by
                elif accepted_by and uid != accepted_by:
                    recipient_id = accepted_by

            col_set = _get_chat_columns(cursor)

            fields = ['task_id', 'message']
            values = [task_id, message]

            if 'user_id' in col_set:
                fields.append('user_id')
                values.append(uid)

            if 'sender_id' in col_set:
                fields.append('sender_id')
                values.append(uid)

            if 'receiver_id' in col_set:
                fields.append('receiver_id')
                values.append(recipient_id if recipient_id else uid)

            if 'user_name' in col_set:
                fields.append('user_name')
                values.append(user_name)

            if 'timestamp' in col_set:
                fields.append('timestamp')
                values.append(now_dt)

            if 'created_at' in col_set:
                fields.append('created_at')
                values.append(now_dt)

            if 'message_type' in col_set:
                fields.append('message_type')
                values.append('text')

            if 'is_read' in col_set:
                fields.append('is_read')
                values.append(False)

            placeholders = ', '.join([PH] * len(fields))
            cols_sql = ', '.join(fields)

            cursor.execute(f'''
                INSERT INTO chat_messages ({cols_sql})
                VALUES ({placeholders})
                RETURNING id
            ''', tuple(values))
            inserted = cursor.fetchone()
            msg_id = inserted['id'] if inserted and isinstance(inserted, dict) and 'id' in inserted else (inserted[0] if inserted else None)

            # In-app DB notification insert
            if recipient_id:
                task_title = task_dict.get("title") or "Task"
                notif_title = f'💬 Message from {user_name}'
                notif_body = f'{user_name}: New message on "{task_title}"'
                try:
                    notif_data = json.dumps({
                        'type': 'chat',
                        'taskId': str(task_id),
                        'task_id': str(task_id),
                        'senderName': user_name,
                        'senderId': str(uid)
                    })
                    cursor.execute(f'''
                        INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, data, created_at)
                        VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                    ''', (recipient_id, task_id, 'chat_message', notif_title, notif_body, 'unread', notif_data, timestamp_iso))
                except Exception as n_err:
                    print(f'[Chat] DB notification insert warning: {n_err}')

        # ── Database transaction is committed immediately here ──

        # Emit via Socket.IO if available (memory operation, instant)
        try:
            room = f'task_{task_id}'
            socketio.emit('new_message', {
                'id': msg_id,
                'taskId': task_id,
                'userId': uid,
                'userName': user_name,
                'message': message,
                'timestamp': timestamp_iso
            }, room=room)
        except Exception as se:
            print(f'[Chat] Socket.IO emit error: {se}')

        # Dispatch FCM directly (matching task_accepted / task_completed) so Gunicorn
        # workers never kill or drop chat push notifications before delivery.
        fcm_sent = False
        if recipient_id:
            try:
                fcm_sent = bool(send_fcm_to_user(
                    recipient_id,
                    notif_title,
                    notif_body,
                    data={
                        'type': 'chat',
                        'task_id': str(task_id),
                        'taskId': str(task_id),
                        'sender_name': str(user_name),
                        'sender_id': str(uid),
                        'message_id': str(msg_id or ''),
                    },
                    channel='workmate4u_chat'
                ))
                print(f'[Chat] FCM to recipient={recipient_id} (sender={uid}) sent={fcm_sent}')
            except Exception as fe:
                print(f'[Chat] FCM error for recipient={recipient_id}: {fe}')
            try:
                send_push_to_user(recipient_id, notif_title, notif_body, f'/chat/{task_id}')
            except Exception as pe:
                print(f'[Chat] WebPush error: {pe}')
        else:
            print(f'[Chat] ⚠️ No recipient_id for task={task_id} sender={uid} posted_by={posted_by} accepted_by={accepted_by}')

        return jsonify({
            'success': True,
            'fcm_sent': fcm_sent,
            'message': {
                'id': msg_id,
                'taskId': task_id,
                'userId': uid,
                'userName': user_name,
                'message': message,
                'timestamp': timestamp_iso
            }
        })
    except Exception as e:
        import traceback
        traceback.print_exc()
        print(f'[Chat] Error sending message for task {task_id}: {e}')
        return jsonify({'success': False, 'message': f'Server error: {str(e)}'}), 500


@app.route('/api/chat/unread', methods=['GET'])
@require_auth
def get_unread_count():
    """Get unread message count (for backward compatibility)"""
    # This endpoint maintained for compatibility, but Socket.IO handles real-time updates
    return jsonify({
        'success': True,
        'unreadCount': 0
    })


# ========================================
# PHOTO PROOF & OTP API
# ========================================

@app.route('/api/task/<int:task_id>/generate-otp', methods=['POST'])
@require_auth
def generate_delivery_otp(task_id):
    """Generate OTP for delivery verification"""
    import random
    otp = str(random.randint(1000, 9999))
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    
    with get_db() as (cursor, conn):
        # Check if OTP already exists
        cursor.execute(f'''
            SELECT * FROM task_proofs WHERE task_id = {PH} AND proof_type = {PH} AND otp_verified = {PH}
        ''', (task_id, 'delivery_otp', False if config.USE_POSTGRES else 0))
        existing = cursor.fetchone()
        
        if existing:
            return jsonify({
                'success': True,
                'otp': dict_from_row(existing)['otp_code'],
                'message': 'OTP already generated'
            })
        
        cursor.execute(f'''
            INSERT INTO task_proofs (task_id, user_id, proof_type, otp_code, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH})
        ''', (task_id, request.user_id, 'delivery_otp', otp, now))
    
    return jsonify({
        'success': True,
        'otp': otp,
        'message': 'Share this OTP with the helper for delivery verification'
    })


@app.route('/api/task/<int:task_id>/verify-otp', methods=['POST'])
@require_auth
def verify_delivery_otp(task_id):
    """Verify delivery OTP"""
    data = request.get_json()
    otp = data.get('otp')
    
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            SELECT * FROM task_proofs 
            WHERE task_id = {PH} AND proof_type = {PH} AND otp_code = {PH}
        ''', (task_id, 'delivery_otp', otp))
        proof = cursor.fetchone()
        
        if not proof:
            return jsonify({'success': False, 'message': 'Invalid OTP'}), 400
        
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        cursor.execute(f'''
            UPDATE task_proofs SET otp_verified = {PH}, notes = {PH}
            WHERE id = {PH}
        ''', (True if config.USE_POSTGRES else 1, f'Verified at {now}', dict_from_row(proof)['id']))
    
    return jsonify({
        'success': True,
        'message': 'OTP verified successfully! Delivery confirmed.'
    })


@app.route('/api/task/<int:task_id>/upload-proof', methods=['POST'])
@require_auth
def upload_proof(task_id):
    """Upload photo proof for task"""
    data = request.get_json()
    proof_type = data.get('type', 'photo')  # pickup, delivery, photo
    image_url = data.get('imageUrl')  # Base64 or URL
    notes = data.get('notes', '')
    
    # Validate upload size (max 2.8MB base64)
    if image_url and len(image_url) > 2800000:
        return jsonify({'success': False, 'message': 'Image too large. Maximum 2MB allowed.'}), 400
    
    # Validate image type if base64
    if image_url and image_url.startswith('data:') and not image_url.startswith('data:image/'):
        return jsonify({'success': False, 'message': 'Only image uploads are allowed'}), 400
    
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            INSERT INTO task_proofs (task_id, user_id, proof_type, image_url, notes, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (task_id, request.user_id, proof_type, image_url, notes, now))
    
    return jsonify({
        'success': True,
        'message': f'{proof_type.title()} proof uploaded successfully'
    })


@app.route('/api/task/<int:task_id>/proofs', methods=['GET'])
@require_auth
def get_task_proofs(task_id):
    """Get all proofs for a task"""
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            SELECT tp.*, u.name as uploaded_by_name 
            FROM task_proofs tp
            JOIN users u ON tp.user_id = u.id
            WHERE tp.task_id = {PH}
            ORDER BY tp.created_at ASC
        ''', (task_id,))
        proofs = [dict_from_row(row) for row in cursor.fetchall()]
    
    return jsonify({
        'success': True,
        'proofs': proofs
    })


# ========================================
# RATINGS & REVIEWS API
# ========================================

@app.route('/api/task/<int:task_id>/rate', methods=['POST'])
@require_auth
def rate_user(task_id):
    """Rate a user after task completion"""
    _ensure_helper_ratings_review()
    data = request.get_json()
    rating = int(data.get('rating', 5))
    review = data.get('review', '')
    punctuality = int(data.get('punctuality', 5))
    communication = int(data.get('communication', 5))
    quality = int(data.get('quality', 5))
    
    if not 1 <= rating <= 5:
        return jsonify({'success': False, 'message': 'Rating must be between 1-5'}), 400
    
    with get_db() as (cursor, conn):
        # Get task
        cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
        task = dict_from_row(cursor.fetchone())
        
        if not task:
            return jsonify({'success': False, 'message': 'Task not found'}), 404
        
        # Determine who to rate
        if request.user_id == task['posted_by']:
            rated_id = task['accepted_by']
        else:
            rated_id = task['posted_by']
        
        if not rated_id:
            return jsonify({'success': False, 'message': 'No one to rate'}), 400
        
        # Check if already rated
        cursor.execute(f'''
            SELECT * FROM helper_ratings 
            WHERE task_id = {PH} AND rater_id = {PH}
        ''', (task_id, request.user_id))
        
        if cursor.fetchone():
            return jsonify({'success': False, 'message': 'Already rated'}), 400
        
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        task_title = task.get('title', '')
        
        # Add rating (store task_title to survive task deletion)
        cursor.execute(f'''
            INSERT INTO helper_ratings (task_id, rater_id, rated_id, rating, review, punctuality, communication, quality, task_title, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (task_id, request.user_id, rated_id, rating, review, punctuality, communication, quality, task_title, now))
        
        # Update user's average rating
        cursor.execute(f'''
            SELECT AVG(rating) as avg_rating FROM helper_ratings WHERE rated_id = {PH}
        ''', (rated_id,))
        avg = dict_from_row(cursor.fetchone())
        
        cursor.execute(f'''
            UPDATE users SET rating = {PH} WHERE id = {PH}
        ''', (round(float(avg['avg_rating']), 2), rated_id))
        
        # Update helper level based on completed tasks
        cursor.execute(f'SELECT tasks_completed FROM users WHERE id = {PH}', (rated_id,))
        user_data = dict_from_row(cursor.fetchone())
        tasks_done = user_data['tasks_completed'] or 0
        
        if tasks_done >= 100:
            level = 'platinum'
        elif tasks_done >= 50:
            level = 'gold'
        elif tasks_done >= 20:
            level = 'silver'
        else:
            level = 'bronze'
        
        cursor.execute(f'UPDATE users SET helper_level = {PH} WHERE id = {PH}', (level, rated_id))
    
    return jsonify({
        'success': True,
        'message': 'Rating submitted successfully'
    })


@app.route('/api/user/<user_id>/reviews', methods=['GET'])
@require_auth
def get_user_reviews(user_id):
    """Get reviews for a user"""
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            SELECT hr.*, u.name as rater_name, COALESCE(t.title, hr.task_title, 'Task') as task_title
            FROM helper_ratings hr
            LEFT JOIN users u ON hr.rater_id = u.id
            LEFT JOIN tasks t ON hr.task_id = t.id
            WHERE hr.rated_id = {PH}
            ORDER BY hr.created_at DESC
            LIMIT 20
        ''', (user_id,))
        reviews = [dict_from_row(row) for row in cursor.fetchall()]
        
        # Get stats
        cursor.execute(f'''
            SELECT 
                COUNT(*) as total_reviews,
                AVG(rating) as avg_rating,
                AVG(punctuality) as avg_punctuality,
                AVG(communication) as avg_communication,
                AVG(quality) as avg_quality
            FROM helper_ratings WHERE rated_id = {PH}
        ''', (user_id,))
        stats = dict_from_row(cursor.fetchone())
    
    return jsonify({
        'success': True,
        'reviews': reviews,
        'stats': {
            'totalReviews': stats['total_reviews'] or 0,
            'avgRating': round(float(stats['avg_rating'] or 5), 1),
            'avgPunctuality': round(float(stats['avg_punctuality'] or 5), 1),
            'avgCommunication': round(float(stats['avg_communication'] or 5), 1),
            'avgQuality': round(float(stats['avg_quality'] or 5), 1)
        }
    })


# ========================================
# REFERRAL API
# ========================================

def generate_referral_code(user_id):
    """Generate unique referral code"""
    hash_input = f"{user_id}{secrets.token_hex(4)}"
    return 'TE' + hashlib.md5(hash_input.encode()).hexdigest()[:6].upper()


@app.route('/api/referral/code', methods=['GET'])
@require_auth
def get_referral_code():
    """Get or generate user's referral code"""
    with get_db() as (cursor, conn):
        cursor.execute(f'SELECT referral_code FROM users WHERE id = {PH}', (request.user_id,))
        user = dict_from_row(cursor.fetchone())
        
        if user['referral_code']:
            code = user['referral_code']
        else:
            code = generate_referral_code(request.user_id)
            cursor.execute(f'UPDATE users SET referral_code = {PH} WHERE id = {PH}', (code, request.user_id))
    
    return jsonify({
        'success': True,
        'referralCode': code,
        'shareUrl': f'https://taskearn.com/signup?ref={code}'
    })


@app.route('/api/referral/apply', methods=['POST'])
@require_auth
def apply_referral_code():
    """Apply referral code during signup"""
    data = request.get_json()
    code = data.get('code', '').upper()
    
    with get_db() as (cursor, conn):
        # Find referrer
        cursor.execute(f'SELECT id, name FROM users WHERE referral_code = {PH}', (code,))
        referrer = cursor.fetchone()
        
        if not referrer:
            return jsonify({'success': False, 'message': 'Invalid referral code'}), 400
        
        referrer = dict_from_row(referrer)
        
        if referrer['id'] == request.user_id:
            return jsonify({'success': False, 'message': 'Cannot use your own code'}), 400
        
        # Check if already referred
        cursor.execute(f'SELECT referred_by FROM users WHERE id = {PH}', (request.user_id,))
        user = dict_from_row(cursor.fetchone())
        
        if user['referred_by']:
            return jsonify({'success': False, 'message': 'Already used a referral code'}), 400
        
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        reward = 50  # ₹50 for both
        
        # Create referral record
        cursor.execute(f'''
            INSERT INTO referrals (referrer_id, referred_id, referral_code, reward_amount, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH})
        ''', (referrer['id'], request.user_id, code, reward, now))
        
        # Update referred_by
        cursor.execute(f'UPDATE users SET referred_by = {PH} WHERE id = {PH}', (referrer['id'], request.user_id))
        
        # Add reward to new user's wallet
        wallet = get_or_create_wallet(request.user_id, wallet_role=_resolve_wallet_role_for_request())
        new_balance = float(wallet['balance']) + reward
        
        cursor.execute(f'''
            UPDATE wallets SET balance = {PH}, total_cashback = total_cashback + {PH}, updated_at = {PH}
            WHERE id = {PH}
        ''', (new_balance, reward, now, wallet['id']))
        
        cursor.execute(f'''
            INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (wallet['id'], request.user_id, 'referral_bonus', reward, new_balance, f'Referral bonus from {referrer["name"]}', now))
        
        # Mark referred user as rewarded
        cursor.execute(f'''
            UPDATE referrals SET referred_rewarded = {PH}
            WHERE referrer_id = {PH} AND referred_id = {PH}
        ''', (True if config.USE_POSTGRES else 1, referrer['id'], request.user_id))
    
    return jsonify({
        'success': True,
        'message': f'₹{reward} bonus added to your wallet!',
        'reward': reward
    })


@app.route('/api/referral/stats', methods=['GET'])
@require_auth
def get_referral_stats():
    """Get referral statistics"""
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            SELECT COUNT(*) as total, SUM(reward_amount) as total_earned
            FROM referrals WHERE referrer_id = {PH} AND referrer_rewarded = {PH}
        ''', (request.user_id, True if config.USE_POSTGRES else 1))
        stats = dict_from_row(cursor.fetchone())
        
        cursor.execute(f'''
            SELECT r.*, u.name as referred_name, u.joined_at
            FROM referrals r
            JOIN users u ON r.referred_id = u.id
            WHERE r.referrer_id = {PH}
            ORDER BY r.created_at DESC
        ''', (request.user_id,))
        referrals = [dict_from_row(row) for row in cursor.fetchall()]
    
    return jsonify({
        'success': True,
        'stats': {
            'totalReferrals': stats['total'] or 0,
            'totalEarned': float(stats['total_earned'] or 0)
        },
        'referrals': referrals
    })


# ========================================
# SOS EMERGENCY API
# ========================================

@app.route('/api/sos/alert', methods=['POST'])
@require_auth
def create_sos_alert():
    """Create emergency SOS alert"""
    data = request.get_json()
    task_id = data.get('taskId')
    latitude = data.get('latitude')
    longitude = data.get('longitude')
    alert_type = data.get('alertType', 'emergency')
    
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            INSERT INTO sos_alerts (user_id, task_id, latitude, longitude, alert_type, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (request.user_id, task_id, latitude, longitude, alert_type, now))
        
        # Get user details for notification
        cursor.execute(f'SELECT name, phone FROM users WHERE id = {PH}', (request.user_id,))
        user = dict_from_row(cursor.fetchone())
    
    alert_id = cursor.lastrowid

    # Notify all admins via push + in-app notification
    try:
        with get_db() as (cursor2, conn2):
            cursor2.execute(f"SELECT id FROM users WHERE is_admin = TRUE OR role = 'admin'")
            admins = cursor2.fetchall()
        admin_ids = [str(row[0]) for row in (admins or [])]
        sos_body = f"🆘 SOS from {user.get('name', 'User')} (ID {request.user_id}). Immediate action required."
        now_n = datetime.datetime.now(datetime.timezone.utc).isoformat()
        for admin_id in admin_ids:
            send_push_to_user(admin_id, '🆘 Emergency SOS Alert', sos_body, '/admin.html')
            try:
                with get_db() as (cn, co):
                    cn.execute(f'''
                        INSERT INTO notifications (user_id, notification_type, title, message, status, created_at)
                        VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                    ''', (admin_id, 'sos_alert', '🆘 SOS Alert', sos_body, 'unread', now_n))
            except Exception:
                pass
    except Exception as e:
        print(f'[SOS] Could not notify admins: {e}')

    return jsonify({
        'success': True,
        'message': 'SOS alert sent! Emergency contacts have been notified.',
        'alertId': alert_id
    })


@app.route('/api/sos/resolve/<int:alert_id>', methods=['POST'])
@require_auth
def resolve_sos_alert(alert_id):
    """Resolve SOS alert"""
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            UPDATE sos_alerts SET status = {PH}, resolved_at = {PH}
            WHERE id = {PH} AND user_id = {PH}
        ''', ('resolved', now, alert_id, request.user_id))
    
    return jsonify({
        'success': True,
        'message': 'SOS alert resolved'
    })


# ========================================
# SCHEDULED TASKS API
# ========================================

@app.route('/api/scheduled-tasks', methods=['GET'])
@require_auth
def get_scheduled_tasks():
    """Get user's scheduled tasks"""
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            SELECT * FROM scheduled_tasks 
            WHERE user_id = {PH} AND is_active = {PH}
            ORDER BY next_run ASC
        ''', (request.user_id, True if config.USE_POSTGRES else 1))
        tasks = [dict_from_row(row) for row in cursor.fetchall()]
    
    return jsonify({
        'success': True,
        'scheduledTasks': tasks
    })


@app.route('/api/scheduled-tasks', methods=['POST'])
@require_auth
def create_scheduled_task():
    """Create a scheduled/recurring task"""
    data = request.get_json()
    task_template = data.get('taskTemplate')  # JSON string of task details
    schedule_type = data.get('scheduleType', 'once')  # once, daily, weekly
    schedule_time = data.get('scheduleTime')
    schedule_days = data.get('scheduleDays', '')  # comma-separated days for weekly
    next_run = data.get('nextRun')
    
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            INSERT INTO scheduled_tasks (user_id, task_template, schedule_type, schedule_time, schedule_days, next_run, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
        ''', (request.user_id, task_template, schedule_type, schedule_time, schedule_days, next_run, now))
    
    return jsonify({
        'success': True,
        'message': 'Scheduled task created',
        'id': cursor.lastrowid
    })


@app.route('/api/scheduled-tasks/<int:schedule_id>', methods=['DELETE'])
@require_auth
def delete_scheduled_task(schedule_id):
    """Delete a scheduled task"""
    with get_db() as (cursor, conn):
        cursor.execute(f'''
            UPDATE scheduled_tasks SET is_active = {PH}
            WHERE id = {PH} AND user_id = {PH}
        ''', (False if config.USE_POSTGRES else 0, schedule_id, request.user_id))
    
    return jsonify({
        'success': True,
        'message': 'Scheduled task cancelled'
    })


# ========================================
# HELPER DASHBOARD API
# ========================================

@app.route('/api/helper/dashboard', methods=['GET'])
@require_auth
def get_helper_dashboard():
    """Get helper earnings dashboard"""
    try:
        with get_db() as (cursor, conn):
            # Get user stats
            cursor.execute(f'SELECT * FROM users WHERE id = {PH}', (request.user_id,))
            user_row = cursor.fetchone()
            if not user_row:
                return jsonify({'success': False, 'message': 'User not found'}), 404
            
            user = dict_from_row(user_row)
            if not user:
                return jsonify({'success': False, 'message': 'Failed to retrieve user data'}), 500
            
            # Get wallet - ensure table exists
            cursor.execute(f'''
                SELECT id, user_id, balance, total_earned FROM wallets 
                WHERE user_id = {PH}
            ''', (request.user_id,))
            wallet_row = cursor.fetchone()
            
            if wallet_row:
                wallet = dict_from_row(wallet_row)
            else:
                # Create wallet if it doesn't exist
                cursor.execute(f'''
                    INSERT INTO wallets (user_id, balance, total_earned)
                    VALUES ({PH}, 0, 0)
                    RETURNING id, user_id, balance, total_earned
                ''', (request.user_id,))
                wallet = dict_from_row(cursor.fetchone())
                conn.commit()
            
            # Today's earnings (use date cast instead of LIKE for timestamp)
            today = datetime.datetime.now(datetime.timezone.utc).date().isoformat()
            cursor.execute(f'''
                SELECT COALESCE(SUM(amount), 0) as today_earnings
                FROM wallet_transactions 
                WHERE user_id = {PH} AND type = {PH} AND created_at::date = {PH}
            ''', (request.user_id, 'earning', today))
            today_row = cursor.fetchone()
            today_data = dict_from_row(today_row) if today_row else {'today_earnings': 0}
            
            # This week's earnings
            week_ago = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=7)).isoformat()
            cursor.execute(f'''
                SELECT COALESCE(SUM(amount), 0) as week_earnings
                FROM wallet_transactions 
                WHERE user_id = {PH} AND type = {PH} AND created_at >= {PH}
            ''', (request.user_id, 'earning', week_ago))
            week_row = cursor.fetchone()
            week_data = dict_from_row(week_row) if week_row else {'week_earnings': 0}
            
            # Tasks completed this month
            month_start = datetime.datetime.now(datetime.timezone.utc).replace(day=1).isoformat()
            cursor.execute(f'''
                SELECT COUNT(*) as month_tasks
                FROM tasks 
                WHERE accepted_by = {PH} AND status = {PH} AND completed_at >= {PH}
            ''', (request.user_id, 'completed', month_start))
            month_row = cursor.fetchone()
            month_tasks = dict_from_row(month_row) if month_row else {'month_tasks': 0}
            
            # Get recent earnings
            cursor.execute(f'''
                SELECT * FROM wallet_transactions 
                WHERE user_id = {PH} AND type = {PH}
                ORDER BY created_at DESC LIMIT 10
            ''', (request.user_id, 'earning'))
            recent_earnings = [dict_from_row(row) for row in cursor.fetchall()]
        
        return jsonify({
            'success': True,
            'dashboard': {
                'walletBalance': float(wallet.get('balance', 0) or 0),
                'totalEarned': float(wallet.get('total_earned', 0) or 0),
                'todayEarnings': float(today_data.get('today_earnings', 0) or 0),
                'weekEarnings': float(week_data.get('week_earnings', 0) or 0),
                'monthTasks': int(month_tasks.get('month_tasks', 0) or 0),
                'totalTasksCompleted': int(user.get('tasks_completed') or 0),
                'rating': float(user.get('rating', 5) or 5),
                'recentEarnings': recent_earnings
            }
        }), 200
    except Exception as e:
        print(f"❌ Error fetching helper dashboard: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Failed to fetch dashboard: {str(e)}'}), 500


# ========================================
# RAZORPAY PAYMENT INTEGRATION
# ========================================

# Try to import razorpay, but don't fail if not available
try:
    import razorpay
    RAZORPAY_AVAILABLE = True
except ImportError:
    razorpay = None
    RAZORPAY_AVAILABLE = False
    print("⚠️ Razorpay library not available")

# Initialize Razorpay client + dynamic credential helper
def _clean_secret_val(raw_val) -> str:
    """Strip quotes/whitespace and reject placeholder tokens."""
    val = (str(raw_val or '')).strip().strip('"').strip("'").strip()
    if not val:
        return ''
    upper = val.upper()
    if upper.startswith('REPLACE_') or upper.endswith('_HERE') or 'XXXXXXXX' in upper:
        return ''
    return val


def _load_settings_from_db(key_names):
    """Safely read requested config keys if stored in a DB settings/config table."""
    candidate_tables = ('app_settings', 'app_config', 'system_settings', 'settings', 'config', 'env_variables')
    key_col_candidates = ('setting_key', 'config_key', 'key_name', 'var_name', 'name', 'key')
    val_col_candidates = ('setting_value', 'config_value', 'var_value', 'value', 'val')
    result = {}
    keys_list = list(key_names or [])
    if not keys_list:
        return result
    try:
        with get_db() as (cursor, _):
            cursor.execute(
                """
                SELECT table_name, column_name
                FROM information_schema.columns
                WHERE table_schema = 'public'
                  AND table_name = ANY(%s)
                """,
                (list(candidate_tables),),
            )
            rows = cursor.fetchall() or []
            table_cols = {}
            for r in rows:
                tname = r['table_name'] if isinstance(r, dict) else r[0]
                cname = r['column_name'] if isinstance(r, dict) else r[1]
                table_cols.setdefault(tname, set()).add(cname)
            for tname in candidate_tables:
                cols = table_cols.get(tname)
                if not cols:
                    continue
                kcol = next((c for c in key_col_candidates if c in cols), None)
                vcol = next((c for c in val_col_candidates if c in cols), None)
                if kcol and vcol:
                    cursor.execute(
                        f"SELECT {kcol} AS k, {vcol} AS v FROM {tname} WHERE {kcol} = ANY(%s)",
                        (keys_list,),
                    )
                    for kr in cursor.fetchall() or []:
                        k = kr['k'] if isinstance(kr, dict) else kr[0]
                        v = kr['v'] if isinstance(kr, dict) else kr[1]
                        cleaned = _clean_secret_val(v)
                        if cleaned:
                            result[k] = cleaned
                    if result:
                        return result
                lower_map = {k.lower(): k for k in keys_list}
                matched_cols = [c for c in cols if c.lower() in lower_map]
                if matched_cols:
                    select_expr = ', '.join(f"{c} AS {c}" for c in matched_cols)
                    cursor.execute(f"SELECT {select_expr} FROM {tname} LIMIT 1")
                    row = cursor.fetchone()
                    if row:
                        row_dict = dict_from_row(row) if not isinstance(row, dict) else row
                        for c in matched_cols:
                            cleaned = _clean_secret_val(row_dict.get(c))
                            if cleaned:
                                result[lower_map[c.lower()]] = cleaned
                        if result:
                            return result
    except Exception:
        pass
    return result


def _load_razorpay_keys_from_db():
    """Safely read RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET if stored in a DB settings/config table."""
    kv = _load_settings_from_db(('RAZORPAY_KEY_ID', 'RAZORPAY_KEY_SECRET'))
    return kv.get('RAZORPAY_KEY_ID', ''), kv.get('RAZORPAY_KEY_SECRET', '')


def get_razorpay_client_and_key():
    """Return a clean Razorpay Client and Key ID using DB variable overrides or environment/config secrets."""
    db_key_id, db_key_secret = _load_razorpay_keys_from_db()
    env_key_id = _clean_secret_val(os.environ.get('RAZORPAY_KEY_ID', '')) or _clean_secret_val(config.clean_env_secret('RAZORPAY_KEY_ID'))
    env_key_secret = _clean_secret_val(os.environ.get('RAZORPAY_KEY_SECRET', '')) or _clean_secret_val(config.clean_env_secret('RAZORPAY_KEY_SECRET'))
    key_id = db_key_id or env_key_id or _clean_secret_val(config.RAZORPAY_KEY_ID)
    key_secret = db_key_secret or env_key_secret or _clean_secret_val(config.RAZORPAY_KEY_SECRET)
    config.RAZORPAY_KEY_ID = key_id
    config.RAZORPAY_KEY_SECRET = key_secret
    if not RAZORPAY_AVAILABLE or not key_id or not key_secret:
        return None, key_id
    return razorpay.Client(auth=(key_id, key_secret)), key_id


@app.route('/api/config/public', methods=['GET'])
def get_public_config():
    """Return public client-safe configuration (NEVER returns secret keys)."""
    _, key_id = get_razorpay_client_and_key()
    return jsonify({
        'success': True,
        'razorpayKeyId': key_id,
        'razorpay_key_id': key_id,
    }), 200


if RAZORPAY_AVAILABLE and config.RAZORPAY_KEY_ID and config.RAZORPAY_KEY_SECRET:
    razorpay_client = razorpay.Client(auth=(config.RAZORPAY_KEY_ID, config.RAZORPAY_KEY_SECRET))
else:
    razorpay_client = None
    if not RAZORPAY_AVAILABLE:
        print("⚠️ Razorpay library not installed")
    else:
        print("⚠️ Razorpay credentials not configured. Payment features will be disabled.")


@app.route('/api/payments/verify', methods=['POST'])
@require_auth
def verify_payment():
    """Verify Razorpay payment and credit wallets with 90/10 split
    
    Request Body (from frontend):
    {
        "orderId": "order_...",
        "paymentId": "pay_...",
        "signature": "signature...",
        "taskId": 123,
        "helperId": 45,
        "amount": 500 (in rupees)
    }
    """
    client, _ = get_razorpay_client_and_key()
    if not client:
        return jsonify({'success': False, 'message': 'Payment service not available'}), 503
    
    data = request.get_json()
    
    # Support both field names (backend convention and frontend convention)
    payment_id = data.get('paymentId') or data.get('razorpayPaymentId')
    order_id = data.get('orderId') or data.get('razorpayOrderId')
    signature = data.get('signature') or data.get('razorpaySignature')
    task_id = data.get('taskId')
    helper_id = data.get('helperId')
    amount = float(data.get('amount', 0))
    
    if not all([payment_id, order_id, task_id, helper_id]):
        return jsonify({'success': False, 'message': 'Missing payment details'}), 400
    
    if amount <= 0:
        return jsonify({'success': False, 'message': 'Invalid amount'}), 400
    
    try:
        # MANDATORY: Verify Razorpay payment signature
        if signature and config.RAZORPAY_KEY_SECRET:
            message = f'{order_id}|{payment_id}'
            expected_signature = hmac.new(
                config.RAZORPAY_KEY_SECRET.encode(),
                message.encode(),
                hashlib.sha256
            ).hexdigest()
            
            if expected_signature != signature:
                print(f"❌ Payment signature verification FAILED for order {order_id}")
                return jsonify({'success': False, 'message': 'Payment verification failed - invalid signature'}), 400
        elif config.RAZORPAY_KEY_SECRET and not signature:
            print(f"❌ Missing payment signature for order {order_id}")
            return jsonify({'success': False, 'message': 'Payment signature required'}), 400
        
        with get_db() as (cursor, conn):
            # Verify task exists and get details
            cursor.execute(f'SELECT * FROM tasks WHERE id = {PH}', (task_id,))
            task = dict_from_row(cursor.fetchone())
            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            
            task_amount = float(amount)
            poster_id = task.get('posted_by')
            
            # CHECK: If task amount > 1000, use wallet auto-payment instead of Razorpay
            if task_amount > 1000:
                print(f"\n💰 AUTO-PAYMENT TRIGGERED (Task > ₹1000)")
                print(f"   Task Amount: ₹{task_amount:.2f}")
                
                # Get poster's wallet
                poster_wallet = get_or_create_wallet(poster_id)
                poster_balance = float(poster_wallet.get('balance', 0))
                
                print(f"   Poster balance: ₹{poster_balance:.2f}")
                
                # Check poster has sufficient balance before deducting
                if poster_balance < task_amount:
                    return jsonify({
                        'success': False,
                        'message': f'Insufficient wallet balance. Need ₹{task_amount:.2f}, have ₹{poster_balance:.2f}. Please top up your wallet first.'
                    }), 400
                
                new_poster_balance = poster_balance - task_amount
                
                cursor.execute(f'''
                    UPDATE wallets
                    SET balance = {PH}
                    WHERE id = {PH}
                ''', (new_poster_balance, poster_wallet.get('id')))
                
                # Record payment deduction
                now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                cursor.execute(f'''
                    INSERT INTO wallet_transactions (
                        wallet_id, user_id, type, amount, balance_after,
                        description, reference_id, task_id, created_at
                    ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (
                    poster_wallet.get('id'), poster_id, 'payment',
                    -task_amount, new_poster_balance,
                    f'Auto-payment for task (> ₹1000)',
                    f'task-{task_id}', task_id, now
                ))
                
                # Credit helper's wallet
                helper_wallet = get_or_create_wallet(helper_id, wallet_role='partner')
                helper_balance = float(helper_wallet.get('balance', 0)) + task_amount
                
                cursor.execute(f'''
                    UPDATE wallets
                    SET balance = {PH}, total_earned = total_earned + {PH}
                    WHERE id = {PH}
                ''', (helper_balance, task_amount, helper_wallet.get('id')))
                
                # Record earned transaction for helper
                cursor.execute(f'''
                    INSERT INTO wallet_transactions (
                        wallet_id, user_id, type, amount, balance_after,
                        description, reference_id, task_id, created_at
                    ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (
                    helper_wallet.get('id'), helper_id, 'earned',
                    task_amount, helper_balance,
                    f'Earned from auto-payment (task > ₹1000)',
                    f'task-{task_id}', task_id, now
                ))
                
                # Mark task as paid
                cursor.execute(f'''
                    UPDATE tasks
                    SET status = {PH}, paid_at = {PH}
                    WHERE id = {PH}
                ''', ('paid', now, task_id))
                
                conn.commit()
                
                print(f"✅ AUTO-PAYMENT PROCESSED")
                print(f"   Poster: ₹{poster_balance:.2f} → ₹{new_poster_balance:.2f}")
                print(f"   Helper: ₹{float(helper_wallet.get('balance', 0)) - task_amount:.2f} → ₹{helper_balance:.2f}")
                
                return jsonify({
                    'success': True,
                    'message': 'Auto-payment processed (wallet deduction)',
                    'paymentMethod': 'wallet',
                    'taskId': task_id,
                    'amount': task_amount,
                    'posterNewBalance': new_poster_balance,
                    'helperNewBalance': helper_balance
                }), 200
            
            # NORMAL RAZORPAY PAYMENT (Task <= 1000)
            print(f"\n✅ RAZORPAY PAYMENT VERIFIED")
            print(f"   Amount: ₹{task_amount:.2f}")
            
            # Calculate split: Helper gets 90%, Company gets 10%
            platform_fee = task_amount * 0.10
            helper_amount = task_amount - platform_fee
            
            print(f"   Helper ({helper_id}): ₹{helper_amount:.2f} (90%)")
            print(f"   Company: ₹{platform_fee:.2f} (10%)")
            
            # Update/Create payment record
            cursor.execute(f'''
                INSERT INTO payments (
                    task_id, poster_id, helper_id, amount, currency,
                    status, razorpay_order_id, razorpay_payment_id,
                    verified_at, platform_fee, created_at
                ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ON CONFLICT (razorpay_order_id) DO UPDATE SET
                    status = 'paid',
                    razorpay_payment_id = {PH},
                    verified_at = {PH},
                    platform_fee = {PH}
            ''', (
                task_id, poster_id, helper_id,
                task_amount, 'INR', 'paid', order_id, payment_id,
                datetime.datetime.now(datetime.timezone.utc).isoformat(),
                platform_fee,
                datetime.datetime.now(datetime.timezone.utc).isoformat(),
                payment_id,
                datetime.datetime.now(datetime.timezone.utc).isoformat(),
                platform_fee
            ))
            
            # Update task status to paid
            cursor.execute(f'''
                UPDATE tasks
                SET status = {PH}, paid_at = {PH}, razorpay_payment_id = {PH}
                WHERE id = {PH}
            ''', (
                'paid',
                datetime.datetime.now(datetime.timezone.utc).isoformat(),
                payment_id,
                task_id
            ))
            
            # Credit helper's wallet (90%)
            helper_wallet = get_or_create_wallet(helper_id, wallet_role='partner')
            helper_balance = float(helper_wallet.get('balance', 0)) + helper_amount
            
            cursor.execute(f'''
                UPDATE wallets
                SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = NOW()
                WHERE id = {PH}
            ''', (helper_balance, helper_amount, helper_wallet.get('id')))
            
            # Record earning transaction for helper
            cursor.execute(f'''
                INSERT INTO wallet_transactions (
                    wallet_id, user_id, type, amount, balance_after,
                    description, created_at
                ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (
                helper_wallet.get('id'), helper_id, 'earned',
                helper_amount, helper_balance,
                f'Earned from task payment (90% split)',
                datetime.datetime.now(datetime.timezone.utc).isoformat()
            ))
            
            # Credit company account (10% commission)
            company_wallet = get_or_create_wallet('1')  # Company ID
            company_balance = float(company_wallet.get('balance', 0)) + platform_fee
            
            cursor.execute(f'''
                UPDATE wallets
                SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = NOW()
                WHERE id = {PH}
            ''', (company_balance, platform_fee, company_wallet.get('id')))
            
            # Record commission transaction for company
            cursor.execute(f'''
                INSERT INTO wallet_transactions (
                    wallet_id, user_id, type, amount, balance_after,
                    description, created_at
                ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (
                company_wallet.get('id'), 1, 'commission',
                platform_fee, company_balance,
                f'Platform commission (10%) from task',
                datetime.datetime.now(datetime.timezone.utc).isoformat()
            ))
            
            conn.commit()
        
        print(f"✅ PAYMENT COMPLETED: Helper credited ₹{helper_amount}, Company credited ₹{platform_fee}")
        
        return jsonify({
            'success': True,
            'message': 'Payment verified and wallets updated successfully',
            'transactionId': payment_id,
            'taskId': task_id,
            'helperCredit': helper_amount,
            'platformCommission': platform_fee
        }), 200
        
    except Exception as e:
        print(f"❌ Error verifying payment: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Payment verification failed: {str(e)}'}), 500


# ========================================
# WALLET PAYMENT ENDPOINTS (Production)
# ========================================

@app.route('/api/payments/wallet-pay', methods=['POST'])
@require_auth
def wallet_payment():
    """Process wallet payment for completed task
    
    Request Body:
    {
        "taskId": 123,
        "amount": 500,
        "helperId": 45
    }
    """
    data = request.get_json()
    task_id = data.get('taskId')
    amount = data.get('amount')
    helper_id = data.get('helperId')
    poster_id = request.user_id
    
    if not all([task_id, amount, helper_id]):
        return jsonify({'success': False, 'message': 'Missing payment details'}), 400
    
    if amount <= 0:
        return jsonify({'success': False, 'message': 'Invalid amount'}), 400
    
    try:
        with get_db() as (cursor, conn):
            # Check poster wallet balance
            cursor.execute(f'''
                SELECT wallet_balance FROM users WHERE id = {PH}
            ''', (poster_id,))
            user = dict_from_row(cursor.fetchone())
            
            if not user or user['wallet_balance'] < amount:
                return jsonify({
                    'success': False, 
                    'message': 'Insufficient wallet balance'
                }), 400
            
            # Calculate split: Helper gets 90%, Company gets 10%
            helper_amount = amount * 0.9
            company_amount = amount * 0.1
            
            # Deduct from poster wallet
            cursor.execute(f'''
                UPDATE users 
                SET wallet_balance = wallet_balance - {PH}
                WHERE id = {PH}
            ''', (amount, poster_id))
            
            # Add to helper wallet
            cursor.execute(f'''
                UPDATE users 
                SET wallet_balance = wallet_balance + {PH}
                WHERE id = {PH}
            ''', (helper_amount, helper_id))
            
            # Add company commission to treasury
            cursor.execute(f'''
                UPDATE company_wallet 
                SET balance = balance + {PH}, total_commissions = total_commissions + {PH}
                WHERE id = 1
            ''', (company_amount, company_amount))
            
            # Create payment record
            transaction_id = f'TXN-{int(time.time())}'
            cursor.execute(f'''
                INSERT INTO payments 
                (task_id, poster_id, helper_id, amount, payment_method, 
                 status, transaction_id, created_at, verified_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (
                task_id, poster_id, helper_id, amount, 'wallet',
                'paid', transaction_id,
                datetime.datetime.now(datetime.timezone.utc).isoformat(),
                datetime.datetime.now(datetime.timezone.utc).isoformat()
            ))
            
            # Update task status
            cursor.execute(f'''
                UPDATE tasks 
                SET status = {PH}, paid_at = {PH}
                WHERE id = {PH}
            ''', (
                'paid',
                datetime.datetime.now(datetime.timezone.utc).isoformat(),
                task_id
            ))
            
            print(f"✅ Wallet payment processed: ₹{amount} from user {poster_id} to {helper_id}")
            
            return jsonify({
                'success': True,
                'message': 'Payment processed successfully',
                'transactionId': transaction_id,
                'amount': amount,
                'helperAmount': helper_amount,
                'companyAmount': company_amount
            }), 200
            
    except Exception as e:
        print(f"❌ Error processing wallet payment: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': 'Payment processing failed'}), 500


# ========================================
# WALLET TOP-UP WITH RAZORPAY (REAL MONEY)
# ========================================

@app.route('/api/payments/wallet-topup-order', methods=['POST'])
@require_auth
def create_wallet_topup_order():
    """Create Razorpay order for wallet top-up (real money)"""
    try:
        client, rzp_key_id = get_razorpay_client_and_key()
        print(f"\n[WALLET] Wallet top-up order request")
        print(f"  Razorpay client initialized: {client is not None}")
        print(f"  Razorpay key prefix: {rzp_key_id[:8] if rzp_key_id else 'MISSING'} (len={len(rzp_key_id)})")

        if not client:
            print("❌ [WALLET] Razorpay client not available")
            return jsonify({
                'success': False,
                'message': 'Payment gateway is not configured on the server (missing/placeholder RAZORPAY_KEY_ID or RAZORPAY_KEY_SECRET).'
            }), 503

        data = request.get_json(silent=True) or {}
        # Frontend sends amount in RUPEES. Convert to paise for Razorpay.
        amount_rupees = int(data.get('amount', 0))
        
        print(f'  Amount (raw rupees from frontend): {amount_rupees}')
        
        if amount_rupees < 10:  # Minimum Rs.10
            return jsonify({'success': False, 'message': 'Minimum top-up is Rs.10'}), 400
        if amount_rupees > 100000:  # Maximum Rs.1,00,000 per transaction
            return jsonify({'success': False, 'message': 'Maximum top-up is Rs.1,00,000'}), 400
        
        amount = amount_rupees * 100  # Convert to paise for Razorpay
        
        print(f'  Amount (converted): {amount} paise (Rs.{amount_rupees})')
        
        
        print(f"[WALLET] Creating Razorpay order for wallet top-up: {amount} paise (₹{amount/100})")
        
        # Create Razorpay order
        topup_role = _resolve_wallet_role_for_request(
            data.get('role') if isinstance(data, dict) else None,
            allow_cross_role_for_partner=True,
        )
        order_data = {
            'amount': amount,
            'currency': 'INR',
            'receipt': f'wallet-{request.user_id}-{int(time.time())}',
            'notes': {
                'userId': str(request.user_id),
                'walletRole': topup_role,
                'type': 'wallet_topup',
                'platform': 'Workmate4u'
            }
        }
        
        print(f"[WALLET] Order data prepared: {order_data}")
        
        try:
            order = client.order.create(data=order_data)
            print(f"✅ [WALLET] Order created: {order['id']}")
        except Exception as razorpay_error:
            err_msg = str(razorpay_error)
            print(f"❌ [WALLET] Razorpay API error: {err_msg}")
            if 'authentication failed' in err_msg.lower():
                key_mode = 'LIVE' if rzp_key_id.startswith('rzp_live_') else ('TEST' if rzp_key_id.startswith('rzp_test_') else 'UNKNOWN')
                print(f"❌ [WALLET] Razorpay rejected API credentials ({key_mode} prefix={rzp_key_id[:10]}). Regenerate/verify RAZORPAY_KEY_ID & RAZORPAY_KEY_SECRET in Railway.")
                return jsonify({
                    'success': False,
                    'message': f'Razorpay authentication failed for server {key_mode} key ({rzp_key_id[:10]}...). Please verify active RAZORPAY_KEY_ID and RAZORPAY_KEY_SECRET in Railway environment variables.'
                }), 502
            return jsonify({'success': False, 'message': f'Failed to create order: {err_msg}'}), 502
        
        response_data = {
            'success': True,
            'orderId': order['id'],
            'amount': amount,
            'currency': 'INR',
            'key': rzp_key_id
        }
        
        print(f"✅ [WALLET] Returning response with order: {response_data}")
        
        return jsonify(response_data), 201
        
    except Exception as e:
        print(f"❌ [WALLET] Error creating order: {type(e).__name__}: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Failed to create order: {str(e)}'}), 500


@app.route('/api/payments/wallet-topup-verify', methods=['POST'])
@require_auth
def verify_wallet_topup():
    """Verify wallet top-up payment with Razorpay signature and credit wallet"""
    try:
        data = request.get_json()
        payment_id = data.get('paymentId')
        order_id = data.get('orderId')
        signature = data.get('signature')
        # Amount is in PAISE (sent from Flutter's _pendingTopUpAmountPaise)
        amount = float(data.get('amount', 0))
        
        print('[WALLET] ===== WALLET TOP-UP VERIFICATION =====')
        print(f'[WALLET] Order ID: {order_id}')
        print(f'[WALLET] Payment ID: {payment_id}')
        print(f'[WALLET] Amount: {amount} paise = Rs.{amount/100}')
        print(f'[WALLET] User: {request.user_id}')
        
        if not all([payment_id, order_id, amount]) or amount <= 0:
            print(f"❌ [WALLET] Missing required fields")
            return jsonify({'success': False, 'message': 'Invalid payment details'}), 400
        
        # CRITICAL: Verify payment with Razorpay using signature
        if not signature:
            print(f"❌ [WALLET] Missing Razorpay signature - cannot verify payment")
            return jsonify({'success': False, 'message': 'Payment signature required'}), 400
        
        print(f"[WALLET] Verifying Razorpay signature...")
        
        # Verify signature
        try:
            get_razorpay_client_and_key()
            if not config.RAZORPAY_KEY_SECRET:
                return jsonify({'success': False, 'message': 'Payment gateway secret is not configured on the server'}), 503
            # Create signature verification string
            verify_string = f"{order_id}|{payment_id}"
            generated_signature = hmac.new(
                config.RAZORPAY_KEY_SECRET.encode(),
                verify_string.encode(),
                hashlib.sha256
            ).hexdigest()
            
            if generated_signature != signature:
                print(f"❌ [WALLET] Signature verification FAILED!")
                print(f"   Expected: {generated_signature}")
                print(f"   Got: {signature}")
                return jsonify({
                    'success': False,
                    'message': 'Payment verification failed - signature mismatch'
                }), 401
            
            print(f"✅ [WALLET] Signature verified successfully")
            
        except Exception as sig_error:
            print(f"❌ [WALLET] Signature verification error: {sig_error}")
            return jsonify({
                'success': False,
                'message': f'Verification error: {str(sig_error)}'
            }), 400
        
        # Payment verified! Now credit wallet
        print(f"[WALLET] Payment verified, crediting wallet...")
        
        # SECURITY: Verify amount from the Razorpay order, not client-supplied amount
        try:
            client, _ = get_razorpay_client_and_key()
            if client:
                rzp_order = client.order.fetch(order_id)
                verified_amount = rzp_order.get('amount', 0)  # in paise
                if verified_amount != amount:
                    print(f"⚠️ [WALLET] Client amount ({amount}) != Razorpay order amount ({verified_amount}), using Razorpay amount")
                    amount = verified_amount
        except Exception as order_err:
            print(f"⚠️ [WALLET] Could not fetch order from Razorpay: {order_err}, using client amount")
        
        with get_db() as (cursor, conn):
            # Idempotency check: skip if already credited by webhook or previous call
            cursor.execute(f'''
                SELECT id FROM wallet_transactions 
                WHERE reference_id = {PH} AND user_id = {PH} AND type = {PH}
            ''', (payment_id, request.user_id, 'razorpay_topup'))
            existing = cursor.fetchone()
            
            if existing:
                print(f"⚠️ [WALLET] Already credited for {payment_id}, returning current balance")
                wallet = get_or_create_wallet(request.user_id, wallet_role=_resolve_wallet_role_for_request())
                return jsonify({
                    'success': True,
                    'message': f'Wallet already credited',
                    'newBalance': float(wallet.get('balance', 0)),
                    'transactionId': payment_id
                }), 200
            
            # Get or create wallet for user
            wallet = get_or_create_wallet(request.user_id, wallet_role=_resolve_wallet_role_for_request())
            current_balance = float(wallet.get('balance', 0))
            credit_amount = amount / 100.0  # Convert from paise to rupees
            new_balance = current_balance + credit_amount
            
            print(f"[WALLET] Current balance: ₹{current_balance}")
            print(f"[WALLET] Crediting: ₹{credit_amount}")
            print(f"[WALLET] New balance: ₹{new_balance}")
            
            # Calculate debt recovery — if user had negative balance, the portion
            # covering that debt is real revenue (penalty collection)
            debt_recovered = 0
            if current_balance < 0:
                debt_recovered = min(credit_amount, abs(current_balance))
                print(f"[WALLET] Debt recovery: ₹{debt_recovered:.2f} from negative balance ₹{current_balance:.2f}")
            
            # Update wallet balance
            cursor.execute(f'''
                UPDATE wallets
                SET balance = {PH}, total_added = total_added + {PH}
                WHERE id = {PH}
            ''', (new_balance, credit_amount, wallet.get('id')))
            
            # Get wallet ID for transaction record
            wallet_id = wallet.get('id')
            if not wallet_id:
                print(f"❌ [WALLET] Wallet ID not found! Wallet dict: {wallet}")
                # Try to fetch it again
                cursor.execute(f'SELECT id FROM wallets WHERE user_id = {PH}', (request.user_id,))
                wallet_row = cursor.fetchone()
                if wallet_row:
                    wallet_id = dict_from_row(wallet_row).get('id')
                    print(f"[WALLET] Fetched wallet_id: {wallet_id}")
            
            # Record transaction
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(f'''
                INSERT INTO wallet_transactions (
                    wallet_id, user_id, type, amount, balance_after,
                    description, reference_id, created_at
                ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (
                wallet_id, request.user_id, 'razorpay_topup',
                credit_amount, new_balance,
                f'Razorpay wallet top-up - ₹{credit_amount:.2f}',
                payment_id, now
            ))
            
            # Credit debt recovery to company wallet as penalty revenue
            if debt_recovered > 0:
                company_wallet = get_or_create_wallet('1')
                company_balance = float(company_wallet.get('balance', 0))
                company_new_balance = company_balance + debt_recovered
                
                cursor.execute(f'''
                    UPDATE wallets
                    SET balance = {PH}, total_earned = total_earned + {PH}, updated_at = {PH}
                    WHERE id = {PH}
                ''', (company_new_balance, debt_recovered, now, company_wallet.get('id')))
                
                cursor.execute(f'''
                    INSERT INTO wallet_transactions (
                        wallet_id, user_id, type, amount, balance_after,
                        description, reference_id, created_at
                    ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (
                    company_wallet.get('id'), '1', 'penalty',
                    debt_recovered, company_new_balance,
                    f'Debt recovery from user {request.user_id} (topped up ₹{credit_amount:.2f}, covered ₹{debt_recovered:.2f} debt)',
                    f'debt-recovery-{request.user_id}', now
                ))
                
                print(f"💰 [WALLET] Debt recovery: ₹{debt_recovered:.2f} credited to company wallet as penalty revenue")
            
            # Auto-clear debt suspension if balance is back to >= 0
            if new_balance >= 0:
                clear_debt_suspension_if_needed(request.user_id, cursor)
            
            conn.commit()
        
        print(f"✅ [WALLET] Wallet credited successfully: ₹{credit_amount}")
        print(f"[WALLET] New balance: ₹{new_balance}")
        print(f"[WALLET] Transaction recorded with ID: {wallet_id}")

        # DB notification for the user
        try:
            import json as _vwt_json
            _vwt_now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            with get_db() as (_vwt_cur, _vwt_conn):
                _vwt_cur.execute(f'''
                    INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (request.user_id, 'wallet_topup',
                      'Wallet Topped Up! 💰',
                      f'₹{credit_amount:.2f} added to your wallet via Razorpay. New balance: ₹{new_balance:.2f}',
                      'unread', _vwt_json.dumps({'type': 'wallet_topup', 'amount': credit_amount}), _vwt_now))
        except Exception as _vwt_notif_err:
            print(f'⚠️ [WALLET] verify DB notification failed: {_vwt_notif_err}')

        # FCM push — notify user their wallet has been topped up
        try:
            print(f'[FCM] Sending wallet_topup (verify) to user {request.user_id}')
            send_fcm_to_user(
                request.user_id,
                '💰 Wallet Topped Up!',
                f'₹{credit_amount:.2f} added to your wallet. Balance: ₹{new_balance:.2f}',
                data={
                    'type': 'wallet_topup',
                    'amount': str(credit_amount),
                    'new_balance': str(new_balance),
                },
                channel='workmate4u_payment',
            )
        except Exception as _fcm_verify_err:
            print(f'[FCM] ❌ verify_wallet_topup FCM failed: {_fcm_verify_err}')

        return jsonify({
            'success': True,
            'message': f'Wallet credited with ₹{credit_amount}',
            'newBalance': float(new_balance),
            'transactionId': payment_id
        }), 200
        
    except Exception as e:
        print(f"❌ [WALLET] Verification failed: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Verification failed: {str(e)}'}), 500


@app.route('/api/payments/wallet-topup-recover', methods=['POST'])
@require_auth
def recover_wallet_topup():
    """Recover wallet top-up when Android UPI switch drops Razorpay SDK callback."""
    try:
        data = request.get_json(silent=True) or {}
        order_id = (data.get('orderId') or '').strip()
        if not order_id:
            return jsonify({'success': False, 'message': 'orderId is required'}), 400

        client, _ = get_razorpay_client_and_key()
        if not client:
            return jsonify({'success': False, 'message': 'Razorpay client unavailable'}), 503

        captured = None
        try:
            pay_list = client.order.payments(order_id) or {}
            for item in pay_list.get('items') or []:
                st = (item.get('status') or '').lower()
                if st in ('captured', 'authorized'):
                    captured = item
                    break
        except Exception as err:
            return jsonify({'success': False, 'status': 'pending', 'message': str(err)}), 200

        if not captured:
            return jsonify({'success': False, 'status': 'pending'}), 200

        payment_id = captured.get('id')
        amount = float(captured.get('amount') or 0)
        if not payment_id or amount <= 0:
            return jsonify({'success': False, 'status': 'pending'}), 200

        wallet_role = _resolve_wallet_role_for_request()
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT id FROM wallet_transactions
                WHERE reference_id = {PH} AND user_id = {PH} AND type = {PH}
            ''', (payment_id, request.user_id, 'razorpay_topup'))
            if cursor.fetchone():
                wallet = get_or_create_wallet(request.user_id, wallet_role=wallet_role)
                return jsonify({
                    'success': True,
                    'message': 'Wallet already credited',
                    'newBalance': float(wallet.get('balance', 0)),
                    'transactionId': payment_id,
                    'recovered': True,
                }), 200

            wallet = get_or_create_wallet(request.user_id, wallet_role=wallet_role)
            current_balance = float(wallet.get('balance', 0))
            credit_amount = amount / 100.0
            new_balance = current_balance + credit_amount
            wallet_id = wallet.get('id')
            cursor.execute(f'''
                UPDATE wallets
                SET balance = {PH}, total_added = total_added + {PH}
                WHERE id = {PH}
            ''', (new_balance, credit_amount, wallet_id))
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(f'''
                INSERT INTO wallet_transactions (
                    wallet_id, user_id, type, amount, balance_after,
                    description, reference_id, created_at
                ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (
                wallet_id, request.user_id, 'razorpay_topup',
                credit_amount, new_balance,
                f'Wallet top-up via Razorpay - ₹{credit_amount:.2f}',
                payment_id, now,
            ))
            conn.commit()
        return jsonify({
            'success': True,
            'message': f'Wallet credited with ₹{credit_amount:.2f}',
            'newBalance': float(new_balance),
            'transactionId': payment_id,
            'recovered': True,
        }), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/payments/<payment_id>', methods=['GET'])
@require_auth
def get_payment_status(payment_id):
    """Get payment status by Razorpay payment ID"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT * FROM payments 
                WHERE razorpay_payment_id = {PH} OR razorpay_order_id = {PH}
            ''', (payment_id, payment_id))
            payment = dict_from_row(cursor.fetchone())
            
            if not payment:
                return jsonify({'success': False, 'message': 'Payment not found'}), 404
            
            return jsonify({
                'success': True,
                'payment': {
                    'id': payment['id'],
                    'taskId': payment['task_id'],
                    'amount': float(payment['amount']),
                    'platformFee': float(payment['platform_fee'] or 0),
                    'status': payment['status'],
                    'createdAt': payment['created_at'],
                    'verifiedAt': payment['verified_at'],
                    'razorpayPaymentId': payment['razorpay_payment_id'],
                    'razorpayOrderId': payment['razorpay_order_id']
                }
            }), 200
            
    except Exception as e:
        print(f"❌ Error getting payment status: {e}")
        return jsonify({'success': False, 'message': 'Failed to get payment status'}), 500


@app.route('/api/payments/history', methods=['GET'])
@require_auth
def get_payment_history():
    """Get payment history for user (as payer or receiver)"""
    try:
        with get_db() as (cursor, conn):
            # Get payments made (as poster)
            cursor.execute(f'''
                SELECT * FROM payments 
                WHERE poster_id = {PH}
                ORDER BY created_at DESC LIMIT 50
            ''', (request.user_id,))
            made_payments = [dict_from_row(row) for row in cursor.fetchall()]
            
            # Get payments received (as helper)
            cursor.execute(f'''
                SELECT * FROM payments 
                WHERE helper_id = {PH}
                ORDER BY created_at DESC LIMIT 50
            ''', (request.user_id,))
            received_payments = [dict_from_row(row) for row in cursor.fetchall()]
            
            return jsonify({
                'success': True,
                'made': [
                    {
                        'id': p['id'],
                        'taskId': p['task_id'],
                        'amount': float(p['amount']),
                        'status': p['status'],
                        'createdAt': p['created_at'],
                        'verifiedAt': p['verified_at'],
                        'type': 'made'
                    } for p in made_payments
                ],
                'received': [
                    {
                        'id': p['id'],
                        'taskId': p['task_id'],
                        'amount': float(p['amount']) * 0.9,  # Helper receives 90%
                        'platformFee': float(p['amount']) * 0.1,
                        'status': p['status'],
                        'createdAt': p['created_at'],
                        'verifiedAt': p['verified_at'],
                        'type': 'received'
                    } for p in received_payments
                ]
            }), 200
            
    except Exception as e:
        print(f"❌ Error getting payment history: {e}")
        return jsonify({'success': False, 'message': 'Failed to get payment history'}), 500


@app.route('/api/payments/webhook', methods=['POST'])
def payment_webhook():
    """Razorpay webhook handler for payment events
    
    Handles:
    - payment.authorized
    - payment.failed
    - payment.captured
    
    Signature verification is optional - works without webhook secret for testing.
    """
    try:
        # Get webhook secret from DB config override or environment
        db_wh = _load_settings_from_db(('RAZORPAY_WEBHOOK_SECRET',))
        webhook_secret = db_wh.get('RAZORPAY_WEBHOOK_SECRET') or _clean_secret_val(os.getenv('RAZORPAY_WEBHOOK_SECRET', ''))
        
        # Get request data
        raw_body = request.get_data(as_text=True)
        signature = request.headers.get('X-Razorpay-Signature', '')
        
        # Verify signature — mandatory in production
        if webhook_secret and signature:
            expected_signature = hmac.new(
                webhook_secret.encode('utf-8'),
                raw_body.encode('utf-8'),
                hashlib.sha256
            ).hexdigest()
            
            if not hmac.compare_digest(signature, expected_signature):
                print(f"❌ Invalid webhook signature received")
                return jsonify({'success': False, 'message': 'Invalid signature'}), 401
            
            print("✅ Webhook signature verified")
        elif not webhook_secret:
            print("❌ Webhook secret not configured — rejecting request")
            return jsonify({'success': False, 'message': 'Webhook not configured'}), 503
        elif not signature:
            print("❌ Missing webhook signature — rejecting request")
            return jsonify({'success': False, 'message': 'Signature required'}), 401
        
        # Parse JSON payload
        data = json.loads(raw_body)
        event = data.get('event')
        payload = data.get('payload')
        if not isinstance(payload, dict):
            payload = {}
        
        print(f"📨 Razorpay Webhook Event: {event}")
        
        if event in ('payment.authorized', 'payment.captured', 'order.paid'):
            payment_wrapper = payload.get('payment')
            payment_entity = payment_wrapper.get('entity') if isinstance(payment_wrapper, dict) else {}
            if not isinstance(payment_entity, dict):
                payment_entity = {}
            order_wrapper = payload.get('order')
            order_entity = order_wrapper.get('entity') if isinstance(order_wrapper, dict) else {}
            if not isinstance(order_entity, dict):
                order_entity = {}

            payment_id = payment_entity.get('id')
            order_id = payment_entity.get('order_id') or order_entity.get('id')
            raw_amt = payment_entity.get('amount') if payment_entity.get('amount') is not None else order_entity.get('amount_paid', 0)
            amount = float(raw_amt or 0) / 100.0  # Convert paise to rupees

            # Razorpay sends "notes": [] (a list) when empty — guard before calling .get()
            raw_notes = payment_entity.get('notes')
            if not isinstance(raw_notes, dict):
                raw_notes = order_entity.get('notes')
            notes = raw_notes if isinstance(raw_notes, dict) else {}
            
            print(f"💰 Webhook {event}: payment={payment_id}, order={order_id}, amount=₹{amount}")
            
            # Check if this is a wallet topup payment
            is_wallet_topup = notes.get('type') == 'wallet_topup'
            topup_user_id = notes.get('userId') or notes.get('user_id')
            
            with get_db() as (cursor, conn):
                if payment_id:
                    # Update payment status
                    cursor.execute(f'''
                        UPDATE payments 
                        SET status = {PH}
                        WHERE razorpay_payment_id = {PH}
                    ''', ('captured' if event in ('payment.captured', 'order.paid') else 'authorized', payment_id))
                    
                    # Also update task status to 'paid' if it's a standard task linked in payments
                    if notes.get('type') != 'store_order':
                        cursor.execute(f'''
                            UPDATE tasks 
                            SET status = {PH}
                            WHERE id IN (
                                SELECT task_id FROM payments WHERE razorpay_payment_id = {PH}
                            )
                        ''', ('paid', payment_id))
                
                # Credit wallet for topup payments (idempotent — skip if already credited)
                if is_wallet_topup and topup_user_id and payment_id and event in ('payment.captured', 'order.paid'):
                    # Check if this payment was already credited (prevent double-credit)
                    cursor.execute(f'''
                        SELECT id FROM wallet_transactions 
                        WHERE reference_id = {PH} AND user_id = {PH} AND type = {PH}
                    ''', (payment_id, topup_user_id, 'razorpay_topup'))
                    existing = cursor.fetchone()
                    
                    if existing:
                        print(f"⚠️ [WEBHOOK] Wallet already credited for {payment_id}, skipping")
                    else:
                        print(f"💳 [WEBHOOK] Crediting wallet for user {topup_user_id}: ₹{amount}")
                        wh_role = str(notes.get('walletRole') or 'poster').strip().lower()
                        if wh_role not in ('poster', 'partner', 'store'):
                            wh_role = 'poster'
                        wallet = get_or_create_wallet(topup_user_id, wallet_role=wh_role)
                        current_balance = float(wallet.get('balance', 0))
                        new_balance = current_balance + amount
                        wallet_id = wallet.get('id')
                        
                        cursor.execute(f'''
                            UPDATE wallets
                            SET balance = {PH}, total_added = total_added + {PH}
                            WHERE id = {PH}
                        ''', (new_balance, amount, wallet_id))
                        
                        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                        cursor.execute(f'''
                            INSERT INTO wallet_transactions (
                                wallet_id, user_id, type, amount, balance_after,
                                description, reference_id, created_at
                            ) VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                        ''', (
                            wallet_id, topup_user_id, 'razorpay_topup',
                            amount, new_balance,
                            f'Wallet top-up via Razorpay - ₹{amount:.2f}',
                            payment_id, now
                        ))
                        
                        print(f"✅ [WEBHOOK] Wallet credited: ₹{amount} → new balance ₹{new_balance}")

                        # DB notification for the user
                        import json as _wh_json
                        try:
                            cursor.execute(f'''
                                INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                            ''', (topup_user_id, 'wallet_topup',
                                  'Wallet Topped Up! 💰',
                                  f'₹{amount:.2f} added to your wallet via Razorpay. New balance: ₹{new_balance:.2f}',
                                  'unread', _wh_json.dumps({'type': 'wallet_topup', 'amount': amount}), now))
                        except Exception as _wh_notif_err:
                            print(f'⚠️ [WEBHOOK] DB notification failed: {_wh_notif_err}')

                        # FCM push
                        try:
                            wh_app_type = 'partner' if wh_role in ('partner', 'store') else 'poster'
                            print(f'[FCM] Sending wallet_topup (webhook) to user {topup_user_id} app_type={wh_app_type}')
                            send_fcm_to_user(
                                topup_user_id,
                                'Wallet Topped Up! 💰',
                                f'₹{amount:.2f} added to your wallet. New balance: ₹{new_balance:.2f}',
                                data={'type': 'wallet_topup', 'amount': str(amount), 'new_balance': str(new_balance)},
                                channel='workmate4u_payment',
                                app_type=wh_app_type,
                            )
                        except Exception as _wh_fcm_err:
                            print(f'[FCM] ❌ webhook wallet_topup FCM failed: {_wh_fcm_err}')
                
                conn.commit()
        
        elif event == 'payment.failed':
            payment_wrapper = payload.get('payment')
            payment_entity = payment_wrapper.get('entity') if isinstance(payment_wrapper, dict) else {}
            if not isinstance(payment_entity, dict):
                payment_entity = {}
            payment_id = payment_entity.get('id')
            error_reason = payment_entity.get('error_reason', 'Unknown')
            
            print(f"❌ Payment failed: {payment_id} - Reason: {error_reason}")
            
            if payment_id:
                with get_db() as (cursor, conn):
                    cursor.execute(f'''
                        UPDATE payments 
                        SET status = {PH}
                        WHERE razorpay_payment_id = {PH}
                    ''', ('failed', payment_id))
                    conn.commit()
        
        return jsonify({'success': True, 'message': 'Webhook received'}), 200
        
    except Exception as e:
        print(f"❌ Webhook error: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': str(e)}), 500


# ========================================
# HEALTH CHECK & DIAGNOSTIC
# ========================================

@app.route('/api/health', methods=['GET'])
def health_check():
    """Health check endpoint"""
    db_connected = False
    db_error = None
    try:
        with get_db() as (cursor, conn):
            cursor.execute('SELECT 1')
            cursor.fetchone()
            db_connected = True
    except Exception as e:
        db_error = str(e)

    return jsonify({
        'success': True,
        'status': 'healthy' if db_connected else 'degraded',
        'database': {
            'connected': db_connected,
            'engine': 'postgresql',
            'error': db_error
        },
        'timestamp': datetime.datetime.now(datetime.timezone.utc).isoformat()
    })


@app.route('/api/diagnostic', methods=['GET'])
@require_admin
def diagnostic():
    """Diagnostic endpoint - admin only"""
    return jsonify({
        'success': True,
        'message': 'Flask API is running correctly',
        'status': 'operational',
        'timestamp': datetime.datetime.now(datetime.timezone.utc).isoformat()
    })


@app.route('/api/init-db', methods=['POST'])
@require_admin
def init_database_endpoint():
    """Manually initialize database tables - admin only"""
    try:
        init_db()
        return jsonify({
            'success': True,
            'message': 'Database initialized successfully',
            'timestamp': datetime.datetime.now(datetime.timezone.utc).isoformat()
        }), 200
    except Exception as e:
        print(f"ERROR during database init: {e}")
        return jsonify({
            'success': False,
            'message': 'Failed to initialize database'
        }), 500


# ========================================
# DATABASE CLEANUP
# ========================================

def cleanup_old_tasks():
    """Delete expired tasks immediately and delete old completed/paid tasks"""
    try:
        with get_db() as (cursor, conn):
            try:
                import json
                now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                thirty_days_ago = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=30)).isoformat()
                
                # Find active tasks that have expired — notify posters then DELETE immediately
                cursor.execute(f'''
                    SELECT id, title, posted_by, price FROM tasks
                    WHERE status = 'active' AND expires_at < {PH}
                ''', (now,))
                expired_tasks = [dict_from_row(r) for r in cursor.fetchall()]
                
                for t in expired_tasks:
                    # Notify poster — insert WITHOUT task_id so there is no FK
                    # reference on a row that is about to be deleted.
                    notif_data = json.dumps({'type': 'task', 'taskId': t['id']})
                    try:
                        cursor.execute(f'''
                            INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                            VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                        ''', (t['posted_by'], 'task_expired',
                              'Task Expired ⏰',
                              f'Your task "{t["title"]}" has expired without being accepted. You can post it again.',
                              'unread', notif_data, now))
                    except Exception:
                        pass
                    # Clean up all FK references then delete the task
                    _safe_delete_tasks(cursor, t['id'])
                    cursor.execute(f'DELETE FROM tasks WHERE id = {PH}', (t['id'],))
                
                if expired_tasks:
                    print(f"✅ Deleted {len(expired_tasks)} expired tasks and notified posters")
                
                # Delete completed/paid tasks older than 30 days.
                # Must fetch IDs first and use _safe_delete_tasks to avoid FK violations.
                cursor.execute(f'''
                    SELECT id FROM tasks
                    WHERE (status = 'completed' OR status = 'paid')
                    AND completed_at IS NOT NULL
                    AND completed_at < {PH}
                ''', (thirty_days_ago,))
                old_rows = cursor.fetchall()
                old_task_ids = [str(r['id'] if isinstance(r, dict) else r[0]) for r in old_rows]
                deleted_count = 0
                if old_task_ids:
                    _safe_delete_tasks(cursor, old_task_ids)
                    cursor.execute(f"DELETE FROM tasks WHERE id IN ({','.join(old_task_ids)})")
                    deleted_count = cursor.rowcount
                
                if deleted_count > 0:
                    print(f"✅ Cleaned up {deleted_count} old completed/paid tasks")
                
                return deleted_count + len(expired_tasks)
            except Exception as query_error:
                print(f"⚠️  Query error during cleanup: {query_error}")
                # Don't crash if cleanup fails
                return 0
    except Exception as e:
        print(f"⚠️  Cleanup error: {e}")
        return 0


def cleanup_expired_suspensions():
    """Auto-clear timer-based suspensions that have expired"""
    try:
        with get_db() as (cursor, conn):
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(f'''
                UPDATE users SET is_suspended = FALSE, suspended_until = NULL, suspension_reason = NULL
                WHERE suspended_until IS NOT NULL AND suspended_until < {PH}
            ''', (now,))
            cleared = cursor.rowcount
            if cleared > 0:
                print(f"✅ Auto-cleared {cleared} expired timer suspension(s)")
            return cleared
    except Exception as e:
        print(f"⚠️  Suspension cleanup error: {e}")
        return 0


def _run_periodic_cleanup():
    """Background thread that periodically cleans up expired suspensions"""
    import time
    while True:
        time.sleep(300)  # Every 5 minutes
        try:
            cleanup_expired_suspensions()
        except Exception as e:
            print(f"⚠️  Periodic suspension cleanup error: {e}")


# ========================================
# CONTACT MESSAGES API
# ========================================

@app.route('/api/contact', methods=['POST'])
@rate_limit('5 per minute')
def submit_contact_message():
    """Save a contact form message"""
    data = request.get_json()
    name = (data.get('from_name') or data.get('name', '')).strip()
    email = (data.get('from_email') or data.get('email', '')).strip()
    subject = data.get('subject', '').strip()
    message = data.get('message', '').strip()

    if not name or not email or not message:
        return jsonify({'success': False, 'message': 'Name, email and message are required'}), 400

    if len(name) > 200 or len(email) > 200 or len(subject) > 500 or len(message) > 10000:
        return jsonify({'success': False, 'message': 'Input too long'}), 400

    # Optional: get user_id from token if logged in
    user_id = None
    auth_header = request.headers.get('Authorization', '')
    if auth_header.startswith('Bearer '):
        token = auth_header[7:]
        if token:
            with get_db() as (cursor, conn):
                cursor.execute(f'SELECT id FROM users WHERE session_token = {PH}', (token,))
                row = cursor.fetchone()
                if row:
                    user_id = dict_from_row(row)['id']

    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                INSERT INTO contact_messages (name, email, subject, message, user_id, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (name, email, subject, message, user_id, 'new', now))
        return jsonify({'success': True, 'message': 'Message received. We will respond within 24 hours.'}), 200
    except Exception as e:
        print(f"Contact message save error: {e}")
        return jsonify({'success': True, 'message': 'Message received'}), 200


@app.route('/api/admin/contact-messages', methods=['GET'])
@require_admin
def get_contact_messages():
    """Get all contact messages (admin only)"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT * FROM contact_messages ORDER BY created_at DESC LIMIT 100')
            messages = [dict_from_row(row) for row in cursor.fetchall()]
        return jsonify({'success': True, 'messages': messages}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


# ========================================
# SUPPORT CHAT & TICKETS API (PostgreSQL + Socket.IO, shared with WorkmateAdmin)
# ========================================
_SUPPORT_TABLES_ENSURED = False
_SUPPORT_ACTIVE_STATUSES = (
    'open', 'unassigned', 'assigned', 'in_progress', 'awaiting_confirmation', 'escalated'
)
_SUPPORT_VALID_STATUSES = (
    'open', 'unassigned', 'assigned', 'in_progress', 'awaiting_confirmation', 'escalated', 'resolved', 'closed', 'expired'
)


def _ensure_support_tables(cursor):
    """Ensure support_tickets and support_messages tables & columns exist."""
    global _SUPPORT_TABLES_ENSURED
    if _SUPPORT_TABLES_ENSURED:
        return
    for stmt in (
        """CREATE TABLE IF NOT EXISTS support_tickets (
            id SERIAL PRIMARY KEY,
            ticket_number VARCHAR(64) UNIQUE NOT NULL,
            channel VARCHAR(32) NOT NULL DEFAULT 'Chat',
            user_id VARCHAR(100),
            customer_name VARCHAR(200),
            customer_email VARCHAR(255),
            customer_phone VARCHAR(50),
            app_flavor VARCHAR(32) DEFAULT 'poster',
            subject TEXT,
            category VARCHAR(120) DEFAULT 'General Support',
            priority VARCHAR(32) DEFAULT 'Medium',
            status VARCHAR(50) DEFAULT 'open',
            assigned_admin_id VARCHAR(100),
            assigned_to VARCHAR(150),
            sla_expires_in VARCHAR(64) DEFAULT '24 hrs',
            expires_at TIMESTAMP DEFAULT (CURRENT_TIMESTAMP + INTERVAL '24 hours'),
            closure_reason VARCHAR(50),
            is_escalated BOOLEAN DEFAULT FALSE,
            is_dev_escalation BOOLEAN DEFAULT FALSE,
            is_vip BOOLEAN DEFAULT FALSE,
            resolution_notes TEXT,
            last_message_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
            resolved_at TIMESTAMP,
            closed_at VARCHAR(100),
            created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
        )""",
        """CREATE TABLE IF NOT EXISTS support_messages (
            id SERIAL PRIMARY KEY,
            ticket_id INTEGER NOT NULL REFERENCES support_tickets(id) ON DELETE CASCADE,
            ticket_number VARCHAR(64),
            sender_id VARCHAR(100),
            sender_name VARCHAR(200),
            sender_type VARCHAR(40) DEFAULT 'customer',
            message TEXT,
            is_solution BOOLEAN DEFAULT FALSE,
            created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
        )""",
        "ALTER TABLE support_tickets ADD COLUMN IF NOT EXISTS app_flavor VARCHAR(32) DEFAULT 'poster'",
        "ALTER TABLE support_tickets ADD COLUMN IF NOT EXISTS assigned_admin_id VARCHAR(100)",
        "ALTER TABLE support_tickets ADD COLUMN IF NOT EXISTS expires_at TIMESTAMP",
        "ALTER TABLE support_tickets ADD COLUMN IF NOT EXISTS closure_reason VARCHAR(50)",
        "ALTER TABLE support_tickets ADD COLUMN IF NOT EXISTS last_message_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP",
        "ALTER TABLE support_tickets ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMP",
        "ALTER TABLE support_tickets ADD COLUMN IF NOT EXISTS closed_at TIMESTAMP",
    ):
        cursor.execute(stmt)
    _SUPPORT_TABLES_ENSURED = True


def _generate_monthly_chat_ticket_number(cursor):
    """Generate TKTC-YYMM-NNN (e.g. TKTC-2612-001) resetting serial to 001 each month (IST)."""
    now_ist = datetime.datetime.now(_IST_TZ)
    yymm = now_ist.strftime('%y%m')
    prefix = f"TKTC-{yymm}-"
    cursor.execute(
        f"""SELECT ticket_number FROM support_tickets
            WHERE ticket_number LIKE {PH}
            ORDER BY id DESC""",
        (f"{prefix}%",),
    )
    rows = cursor.fetchall() or []
    max_seq = 0
    for r in rows:
        d = dict_from_row(r) or {}
        num_str = str(d.get('ticket_number') or '')
        if num_str.startswith(prefix):
            tail = num_str[len(prefix):]
            if tail.isdigit():
                max_seq = max(max_seq, int(tail))
    return f"{prefix}{max_seq + 1:03d}"


def _as_utc_dt(val):
    if not isinstance(val, datetime.datetime):
        return None
    if val.tzinfo is None:
        return val.replace(tzinfo=datetime.timezone.utc)
    return val.astimezone(datetime.timezone.utc)


def _check_and_expire_ticket(cursor, ticket_row):
    """If an active ticket has passed its 24h window, mark expired, append notice, and return updated row."""
    if not ticket_row:
        return ticket_row
    st = str(ticket_row.get('status') or '').lower()
    if st in ('resolved', 'closed', 'expired'):
        return ticket_row

    now_utc = datetime.datetime.now(datetime.timezone.utc)
    exp_dt = _as_utc_dt(ticket_row.get('expires_at'))
    if exp_dt is None:
        created_dt = _as_utc_dt(ticket_row.get('created_at'))
        if created_dt is not None:
            exp_dt = created_dt + datetime.timedelta(hours=24)

    if exp_dt is None or now_utc < exp_dt:
        return ticket_row

    t_num = ticket_row.get('ticket_number') or f"TKTC-{ticket_row.get('id')}"
    exp_text = (
        f"Your 24-hour support session for Ticket #{t_num} has expired. "
        "Please raise a new ticket if you still need assistance."
    )
    cursor.execute(
        f"""UPDATE support_tickets
            SET status = 'expired', closure_reason = 'session_expired_24h',
                closed_at = {PH}, updated_at = CURRENT_TIMESTAMP
            WHERE id = {PH}
            RETURNING *""",
        (now_utc.isoformat(), ticket_row['id']),
    )
    updated_row = dict_from_row(cursor.fetchone()) or {**ticket_row, 'status': 'expired'}
    cursor.execute(
        f"""INSERT INTO support_messages (ticket_id, ticket_number, sender_id, sender_name, sender_type, message)
            VALUES ({PH}, {PH}, 'system', 'Workmate4U Support', 'system', {PH})
            RETURNING id, ticket_id, ticket_number, sender_id, sender_name, sender_type, message, is_solution, created_at""",
        (ticket_row['id'], t_num, exp_text),
    )
    exp_msg = _format_support_message(cursor.fetchone(), t_num)
    _emit_support_socket('support:new_message', t_num, {'ticket_id': t_num, 'message': exp_msg})
    _emit_support_socket('support:status_changed', t_num, {
        'ticket_id': t_num,
        'status': 'expired',
        'closure_reason': 'session_expired_24h',
    })
    uid = ticket_row.get('user_id')
    if uid:
        try:
            send_fcm_to_user(
                str(uid),
                f'Support Session Expired (#{t_num})',
                'Your 24-hour support session has expired. Raise a new ticket if you need more help.',
                data={'type': 'support_chat', 'ticket_id': t_num, 'status': 'expired'},
            )
        except Exception:
            pass
    return updated_row


def _to_iso_utc(val):
    if val is None:
        return datetime.datetime.now(datetime.timezone.utc).isoformat()
    if isinstance(val, datetime.datetime):
        if val.tzinfo is None:
            val = val.replace(tzinfo=datetime.timezone.utc)
        return val.isoformat()
    return str(val)


def _format_support_message(row, ticket_number=None):
    r = dict_from_row(row) or {}
    st = str(r.get('sender_type') or 'customer').lower()
    avatar = '👤' if st in ('customer', 'user') else ('🤖' if st in ('ai', 'bot', 'assistant') else ('⚙️' if st == 'system' else '🎧'))
    t_num = ticket_number or r.get('ticket_number') or ''
    ts = _to_iso_utc(r.get('created_at'))
    return {
        'id': f"db-msg-{r.get('id')}",
        'db_id': r.get('id'),
        'ticket_id': t_num,
        'sender_id': r.get('sender_id'),
        'sender': r.get('sender_name') or ('Customer' if st in ('customer', 'user') else 'Support Member'),
        'sender_type': st,
        'text': r.get('message') or '',
        'message': r.get('message') or '',
        'is_solution': bool(r.get('is_solution')),
        'time': ts,
        'created_at': ts,
        'avatar': avatar,
    }


def _format_support_ticket(row, messages=None):
    r = dict_from_row(row) or {}
    t_num = r.get('ticket_number') or f"TK-{r.get('id')}"
    res = {
        'id': t_num,
        'db_id': r.get('id'),
        'ticket_number': t_num,
        'user_id': r.get('user_id') or '',
        'customer_name': r.get('customer_name') or 'App User',
        'customer_email': r.get('customer_email') or '',
        'customer_phone': r.get('customer_phone') or '',
        'phone': r.get('customer_phone') or '',
        'app_flavor': r.get('app_flavor') or 'poster',
        'category': r.get('category') or 'General Support',
        'priority': r.get('priority') or 'Medium',
        'subject': r.get('subject') or 'Help & Support Chat Request',
        'channel': r.get('channel') or 'In-App Live Chat',
        'status': r.get('status') or 'open',
        'assigned_admin_id': r.get('assigned_admin_id'),
        'assigned_to': r.get('assigned_to'),
        'sla_expires_in': r.get('sla_expires_in') or '24 hrs',
        'expires_at': _to_iso_utc(r.get('expires_at')) if r.get('expires_at') else _to_iso_utc((_as_utc_dt(r.get('created_at')) or datetime.datetime.now(datetime.timezone.utc)) + datetime.timedelta(hours=24)),
        'closure_reason': r.get('closure_reason'),
        'created_at': _to_iso_utc(r.get('created_at')),
        'updated_at': _to_iso_utc(r.get('updated_at')),
        'last_message_at': _to_iso_utc(r.get('last_message_at') or r.get('created_at')),
        'resolved_at': _to_iso_utc(r.get('resolved_at')) if r.get('resolved_at') else None,
        'closed_at': _to_iso_utc(r.get('closed_at')) if r.get('closed_at') else None,
    }
    if messages is not None:
        res['messages'] = messages
    return res


def _find_support_ticket_row(cursor, ticket_ref):
    ref = str(ticket_ref or '').strip()
    if not ref:
        return None
    if ref.isdigit():
        cursor.execute(
            f"SELECT * FROM support_tickets WHERE ticket_number = {PH} OR id = {PH} LIMIT 1",
            (ref, int(ref)),
        )
    else:
        cursor.execute(
            f"SELECT * FROM support_tickets WHERE ticket_number = {PH} LIMIT 1",
            (ref,),
        )
    return dict_from_row(cursor.fetchone())


def _fetch_support_ticket_messages(cursor, db_ticket_id, ticket_number):
    cursor.execute(
        f"""SELECT id, ticket_id, ticket_number, sender_id, sender_name, sender_type, message, is_solution, created_at
            FROM support_messages
            WHERE ticket_id = {PH}
            ORDER BY created_at ASC, id ASC""",
        (db_ticket_id,),
    )
    rows = cursor.fetchall() or []
    return [_format_support_message(r, ticket_number) for r in rows]


def _emit_support_socket(event_name, ticket_number, payload):
    try:
        if ticket_number:
            socketio.emit(event_name, payload, room=f'support_ticket_{ticket_number}')
        socketio.emit(event_name, payload, room='support_admin_desk')
    except Exception as e:
        print(f"⚠️ Support Socket.IO emit skipped: {e}")


def _verify_support_ticket_access(cursor, ticket_row, req_user_id):
    if str(ticket_row.get('user_id') or '') == str(req_user_id):
        return True
    cursor.execute(f'SELECT is_admin FROM users WHERE id = {PH}', (str(req_user_id),))
    u_row = dict_from_row(cursor.fetchone()) or {}
    return bool(u_row.get('is_admin'))


@app.route('/api/support/ticket/create', methods=['POST'])
@require_auth
def backend_support_ticket_create():
    """Create or connect to an active persistent live support ticket."""
    data = request.get_json(silent=True) or request.form.to_dict() or {}
    req_uid = str(request.user_id)
    req_flavor = 'partner' if getattr(request, 'app_type', 'poster') == 'partner' else 'poster'
    app_flavor = str(data.get('app_flavor') or req_flavor).strip().lower()
    if app_flavor not in ('poster', 'partner'):
        app_flavor = req_flavor

    customer_name = str(data.get('customer_name', '')).strip() or 'App User'
    customer_email = str(data.get('customer_email', '')).strip() or getattr(request, 'user_email', '') or 'user@workmate4u.com'
    customer_phone = str(data.get('customer_phone', '')).strip()
    category = str(data.get('category', 'General Support')).strip() or 'General Support'
    subject = str(data.get('subject', '')).strip() or f"{category} Request from {customer_name}"
    message = str(data.get('message', '')).strip() or 'Initiated support chat.'

    with get_db() as (cursor, conn):
        _ensure_support_tables(cursor)

        # Return existing active (non-resolved/non-closed/non-expired) Chat ticket for this user
        cursor.execute(
            f"""SELECT * FROM support_tickets
                WHERE user_id = {PH} AND channel = 'Chat'
                  AND status IN ('open', 'unassigned', 'assigned', 'in_progress', 'awaiting_confirmation', 'escalated')
                ORDER BY COALESCE(last_message_at, created_at) DESC, id DESC
                LIMIT 1""",
            (req_uid,),
        )
        existing = dict_from_row(cursor.fetchone())
        if existing:
            existing = _check_and_expire_ticket(cursor, existing)
            if existing.get('status') in ('resolved', 'closed', 'expired'):
                existing = None
        if existing:
            t_num = existing['ticket_number']
            if message and message not in ('Initiated support chat.', 'User opened Help & Support live chat.'):
                cursor.execute(
                    f"""INSERT INTO support_messages (ticket_id, ticket_number, sender_id, sender_name, sender_type, message)
                        VALUES ({PH}, {PH}, {PH}, {PH}, 'customer', {PH})
                        RETURNING id, ticket_id, ticket_number, sender_id, sender_name, sender_type, message, is_solution, created_at""",
                    (existing['id'], t_num, req_uid, customer_name, message),
                )
                saved_msg = _format_support_message(cursor.fetchone(), t_num)
                cursor.execute(
                    f"UPDATE support_tickets SET last_message_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP WHERE id = {PH}",
                    (existing['id'],),
                )
                _emit_support_socket('support:new_message', t_num, {'ticket_id': t_num, 'message': saved_msg})

            msgs = _fetch_support_ticket_messages(cursor, existing['id'], t_num)
            ticket_obj = _format_support_ticket(existing, msgs)
            return jsonify({
                'success': True,
                'is_existing': True,
                'ticket_id': t_num,
                'ticket': ticket_obj,
            }), 200

        t_num = _generate_monthly_chat_ticket_number(cursor)
        expires_at = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=24)
        cursor.execute(
            f"""INSERT INTO support_tickets (
                    ticket_number, channel, user_id, customer_name, customer_email, customer_phone,
                    app_flavor, subject, category, priority, status, sla_expires_in, expires_at, last_message_at
                ) VALUES ({PH}, 'Chat', {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'Medium', 'open', '24 hrs', {PH}, CURRENT_TIMESTAMP)
                RETURNING *""",
            (t_num, req_uid, customer_name, customer_email, customer_phone, app_flavor, subject, category, expires_at),
        )
        created = dict_from_row(cursor.fetchone())

        cursor.execute(
            f"""INSERT INTO support_messages (ticket_id, ticket_number, sender_id, sender_name, sender_type, message)
                VALUES ({PH}, {PH}, {PH}, {PH}, 'customer', {PH})
                RETURNING id, ticket_id, ticket_number, sender_id, sender_name, sender_type, message, is_solution, created_at""",
            (created['id'], t_num, req_uid, customer_name, message),
        )
        first_msg = _format_support_message(cursor.fetchone(), t_num)

        ack_text = (
            f"Thank you for contacting Workmate4U Support. Your query has been submitted under Ticket #{t_num}. "
            "Our Support Leader is assigning a dedicated support member, and we will reach out to you shortly."
        )
        cursor.execute(
            f"""INSERT INTO support_messages (ticket_id, ticket_number, sender_id, sender_name, sender_type, message)
                VALUES ({PH}, {PH}, 'system', 'Workmate4U Support', 'system', {PH})
                RETURNING id, ticket_id, ticket_number, sender_id, sender_name, sender_type, message, is_solution, created_at""",
            (created['id'], t_num, ack_text),
        )
        ack_msg = _format_support_message(cursor.fetchone(), t_num)
        ticket_obj = _format_support_ticket(created, [first_msg, ack_msg])

    _emit_support_socket('support:ticket_created', t_num, {'ticket_id': t_num, 'ticket': ticket_obj})
    _emit_support_socket('support:new_message', t_num, {'ticket_id': t_num, 'message': first_msg})
    return jsonify({
        'success': True,
        'is_existing': False,
        'ticket_id': t_num,
        'ticket': ticket_obj,
    }), 201


@app.route('/api/support/ticket/<ticket_id>/messages', methods=['GET'])
@require_auth
def backend_support_ticket_messages(ticket_id):
    """Fetch persistent message thread for a support ticket."""
    with get_db() as (cursor, conn):
        _ensure_support_tables(cursor)
        ticket_row = _find_support_ticket_row(cursor, ticket_id)
        if not ticket_row:
            return jsonify({'success': False, 'error': 'Ticket not found'}), 404
        if not _verify_support_ticket_access(cursor, ticket_row, request.user_id):
            return jsonify({'success': False, 'message': 'Forbidden'}), 403

        ticket_row = _check_and_expire_ticket(cursor, ticket_row)
        t_num = ticket_row['ticket_number']
        msgs = _fetch_support_ticket_messages(cursor, ticket_row['id'], t_num)
        return jsonify({
            'success': True,
            'ticket_id': t_num,
            'status': ticket_row.get('status') or 'open',
            'assigned_to': ticket_row.get('assigned_to'),
            'expires_at': _to_iso_utc(ticket_row.get('expires_at')) if ticket_row.get('expires_at') else None,
            'closure_reason': ticket_row.get('closure_reason'),
            'category': ticket_row.get('category') or 'General Support',
            'subject': ticket_row.get('subject') or '',
            'messages': msgs,
        }), 200


@app.route('/api/support/ticket/<ticket_id>/send', methods=['POST'])
@require_auth
def backend_support_ticket_send(ticket_id):
    """Customer sends a message to a persistent support ticket."""
    data = request.get_json(silent=True) or request.form.to_dict() or {}
    text = (data.get('message') or data.get('text') or '').strip()
    if not text:
        return jsonify({'success': False, 'error': 'Message required'}), 400

    with get_db() as (cursor, conn):
        _ensure_support_tables(cursor)
        ticket_row = _find_support_ticket_row(cursor, ticket_id)
        if not ticket_row:
            return jsonify({'success': False, 'error': 'Ticket not found'}), 404
        if not _verify_support_ticket_access(cursor, ticket_row, request.user_id):
            return jsonify({'success': False, 'message': 'Forbidden'}), 403

        ticket_row = _check_and_expire_ticket(cursor, ticket_row)
        t_num = ticket_row['ticket_number']
        curr_st = str(ticket_row.get('status') or '').lower()
        if curr_st in ('resolved', 'closed', 'expired'):
            return jsonify({
                'success': False,
                'status': curr_st,
                'expired': curr_st == 'expired',
                'error': 'Ticket session has ended. Please raise a new ticket.',
            }), 400

        sender_name = str(data.get('sender_name') or ticket_row.get('customer_name') or 'Customer').strip()
        cursor.execute(
            f"""INSERT INTO support_messages (ticket_id, ticket_number, sender_id, sender_name, sender_type, message)
                VALUES ({PH}, {PH}, {PH}, {PH}, 'customer', {PH})
                RETURNING id, ticket_id, ticket_number, sender_id, sender_name, sender_type, message, is_solution, created_at""",
            (ticket_row['id'], t_num, str(request.user_id), sender_name, text),
        )
        saved_msg = _format_support_message(cursor.fetchone(), t_num)

        new_status = ticket_row.get('status') or 'open'
        if new_status == 'awaiting_confirmation':
            new_status = 'in_progress'
        cursor.execute(
            f"UPDATE support_tickets SET status = {PH}, last_message_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP WHERE id = {PH}",
            (new_status, ticket_row['id']),
        )
        msgs = _fetch_support_ticket_messages(cursor, ticket_row['id'], t_num)

    _emit_support_socket('support:new_message', t_num, {'ticket_id': t_num, 'message': saved_msg})
    return jsonify({'success': True, 'ticket_id': t_num, 'message': saved_msg, 'messages': msgs}), 200


@app.route('/api/support/user/<user_id>/active-ticket', methods=['GET'])
@require_auth
def backend_support_user_active_ticket(user_id):
    """Get active persistent support ticket for the authenticated user."""
    req_uid = str(request.user_id)
    with get_db() as (cursor, conn):
        _ensure_support_tables(cursor)
        if str(user_id) != req_uid:
            cursor.execute(f'SELECT is_admin FROM users WHERE id = {PH}', (req_uid,))
            u_row = dict_from_row(cursor.fetchone()) or {}
            if not u_row.get('is_admin'):
                return jsonify({'success': False, 'message': 'Forbidden'}), 403

        cursor.execute(
            f"""SELECT * FROM support_tickets
                WHERE user_id = {PH} AND channel = 'Chat' AND status NOT IN ('resolved', 'closed', 'expired')
                ORDER BY COALESCE(last_message_at, created_at) DESC, id DESC
                LIMIT 1""",
            (str(user_id),),
        )
        ticket_row = dict_from_row(cursor.fetchone())
        if not ticket_row:
            return jsonify({'success': True, 'has_active_ticket': False, 'ticket': None}), 200

        ticket_row = _check_and_expire_ticket(cursor, ticket_row)
        t_num = ticket_row['ticket_number']
        msgs = _fetch_support_ticket_messages(cursor, ticket_row['id'], t_num)
        is_active = str(ticket_row.get('status') or '').lower() not in ('resolved', 'closed', 'expired')
        return jsonify({
            'success': True,
            'has_active_ticket': is_active,
            'ticket': _format_support_ticket(ticket_row, msgs),
        }), 200


# ── Admin Support Chat Endpoints (JWT @require_admin) ───────────────────────

@app.route('/api/admin/support/tickets', methods=['GET'])
@require_admin
def admin_support_tickets_list():
    """Admin: list support tickets filterable by status and search query."""
    status_filter = (request.args.get('status') or '').strip().lower()
    search = (request.args.get('q') or request.args.get('search') or '').strip()
    try:
        limit = min(max(int(request.args.get('limit', 50)), 1), 200)
        offset = max(int(request.args.get('offset', 0)), 0)
    except (TypeError, ValueError):
        limit, offset = 50, 0

    where_clauses = []
    params = []
    if status_filter and status_filter != 'all':
        where_clauses.append(f"LOWER(status) = {PH}")
        params.append(status_filter)
    if search:
        like_q = f"%{search}%"
        where_clauses.append(
            f"(ticket_number ILIKE {PH} OR customer_name ILIKE {PH} OR customer_email ILIKE {PH} OR subject ILIKE {PH} OR category ILIKE {PH})"
        )
        params.extend([like_q, like_q, like_q, like_q, like_q])

    where_sql = f"WHERE {' AND '.join(where_clauses)}" if where_clauses else ""

    with get_db() as (cursor, conn):
        _ensure_support_tables(cursor)
        cursor.execute(
            f"""SELECT * FROM support_tickets
                {where_sql}
                ORDER BY COALESCE(last_message_at, created_at) DESC, id DESC
                LIMIT {PH} OFFSET {PH}""",
            tuple(params + [limit, offset]),
        )
        rows = cursor.fetchall() or []
        tickets = [_format_support_ticket(r) for r in rows]

    return jsonify({'success': True, 'tickets': tickets, 'count': len(tickets)}), 200


@app.route('/api/admin/support/tickets/<ticket_id>', methods=['GET'])
@require_admin
def admin_support_ticket_detail(ticket_id):
    """Admin: get full ticket metadata and message thread."""
    with get_db() as (cursor, conn):
        _ensure_support_tables(cursor)
        ticket_row = _find_support_ticket_row(cursor, ticket_id)
        if not ticket_row:
            return jsonify({'success': False, 'message': 'Ticket not found'}), 404
        t_num = ticket_row['ticket_number']
        msgs = _fetch_support_ticket_messages(cursor, ticket_row['id'], t_num)
        return jsonify({'success': True, 'ticket': _format_support_ticket(ticket_row, msgs)}), 200


@app.route('/api/admin/support/tickets/<ticket_id>/reply', methods=['POST'])
@require_admin
def admin_support_ticket_reply(ticket_id):
    """Admin: send an agent reply to a ticket, broadcast via Socket.IO and FCM."""
    data = request.get_json(silent=True) or request.form.to_dict() or {}
    text = (data.get('message') or data.get('text') or '').strip()
    if not text:
        return jsonify({'success': False, 'message': 'Reply message is required'}), 400

    agent_name = str(data.get('sender_name') or data.get('agent_name') or 'Support Member').strip()
    is_solution = bool(data.get('is_solution', False))

    with get_db() as (cursor, conn):
        _ensure_support_tables(cursor)
        ticket_row = _find_support_ticket_row(cursor, ticket_id)
        if not ticket_row:
            return jsonify({'success': False, 'message': 'Ticket not found'}), 404

        t_num = ticket_row['ticket_number']
        cursor.execute(
            f"""INSERT INTO support_messages (ticket_id, ticket_number, sender_id, sender_name, sender_type, message, is_solution)
                VALUES ({PH}, {PH}, {PH}, {PH}, 'agent', {PH}, {PH})
                RETURNING id, ticket_id, ticket_number, sender_id, sender_name, sender_type, message, is_solution, created_at""",
            (ticket_row['id'], t_num, str(request.user_id), agent_name, text, is_solution),
        )
        saved_msg = _format_support_message(cursor.fetchone(), t_num)

        curr_status = (ticket_row.get('status') or 'open').lower()
        next_status = 'in_progress' if curr_status in ('open', 'unassigned', 'assigned') else curr_status
        cursor.execute(
            f"""UPDATE support_tickets
                SET status = {PH}, assigned_admin_id = COALESCE(assigned_admin_id, {PH}),
                    assigned_to = COALESCE(assigned_to, {PH}),
                    last_message_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
                WHERE id = {PH}""",
            (next_status, str(request.user_id), agent_name, ticket_row['id']),
        )
        target_user_id = ticket_row.get('user_id')

    _emit_support_socket('support:new_message', t_num, {'ticket_id': t_num, 'message': saved_msg})
    if next_status != curr_status:
        _emit_support_socket('support:status_changed', t_num, {'ticket_id': t_num, 'status': next_status, 'assigned_to': agent_name})

    if target_user_id:
        try:
            send_fcm_to_user(
                str(target_user_id),
                f'Support Reply (#{t_num})',
                text[:140],
                data={'type': 'support_chat', 'ticket_id': t_num},
            )
        except Exception:
            pass

    return jsonify({'success': True, 'ticket_id': t_num, 'status': next_status, 'message': saved_msg}), 200


@app.route('/api/admin/support/tickets/<ticket_id>/status', methods=['PATCH', 'POST'])
@require_admin
def admin_support_ticket_status(ticket_id):
    """Admin: update support ticket status and optional assignment."""
    data = request.get_json(silent=True) or request.form.to_dict() or {}
    new_status = str(data.get('status') or '').strip().lower()
    if new_status not in _SUPPORT_VALID_STATUSES:
        return jsonify({'success': False, 'message': f'Invalid status. Must be one of {_SUPPORT_VALID_STATUSES}'}), 400

    assigned_to = data.get('assigned_to')
    with get_db() as (cursor, conn):
        _ensure_support_tables(cursor)
        ticket_row = _find_support_ticket_row(cursor, ticket_id)
        if not ticket_row:
            return jsonify({'success': False, 'message': 'Ticket not found'}), 404

        t_num = ticket_row['ticket_number']
        resolved_sql = "CURRENT_TIMESTAMP" if new_status == 'resolved' else ("NULL" if new_status in ('open', 'in_progress') else "resolved_at")
        closed_val = datetime.datetime.now(datetime.timezone.utc).isoformat() if new_status in ('closed', 'expired') else None
        closure_reason = 'solved' if new_status in ('resolved', 'closed') else ('session_expired_24h' if new_status == 'expired' else None)
        if new_status in ('closed', 'expired'):
            cursor.execute(
                f"""UPDATE support_tickets
                    SET status = {PH},
                        assigned_to = COALESCE({PH}, assigned_to),
                        closure_reason = COALESCE({PH}, closure_reason),
                        resolved_at = {resolved_sql},
                        closed_at = {PH},
                        updated_at = CURRENT_TIMESTAMP
                    WHERE id = {PH}
                    RETURNING *""",
                (new_status, assigned_to, closure_reason, closed_val, ticket_row['id']),
            )
        elif new_status in ('open', 'in_progress'):
            cursor.execute(
                f"""UPDATE support_tickets
                    SET status = {PH},
                        assigned_to = COALESCE({PH}, assigned_to),
                        closure_reason = NULL,
                        resolved_at = NULL,
                        closed_at = NULL,
                        updated_at = CURRENT_TIMESTAMP
                    WHERE id = {PH}
                    RETURNING *""",
                (new_status, assigned_to, ticket_row['id']),
            )
        else:
            cursor.execute(
                f"""UPDATE support_tickets
                    SET status = {PH},
                        assigned_to = COALESCE({PH}, assigned_to),
                        closure_reason = COALESCE({PH}, closure_reason),
                        resolved_at = {resolved_sql},
                        updated_at = CURRENT_TIMESTAMP
                    WHERE id = {PH}
                    RETURNING *""",
                (new_status, assigned_to, closure_reason, ticket_row['id']),
            )
        updated = _format_support_ticket(cursor.fetchone())

        closing_msg = None
        if new_status in ('resolved', 'closed', 'expired'):
            msg_text = (
                f"Your 24-hour support session for Ticket #{t_num} has expired. Please raise a new ticket if you still need assistance."
                if new_status == 'expired'
                else f"Your issue for Ticket #{t_num} has been resolved and this support ticket is now closed. If you have any other query, please raise another ticket."
            )
            cursor.execute(
                f"""INSERT INTO support_messages (ticket_id, ticket_number, sender_id, sender_name, sender_type, message, is_solution)
                    VALUES ({PH}, {PH}, {PH}, 'Workmate4U Support', 'system', {PH}, {PH})
                    RETURNING id, ticket_id, ticket_number, sender_id, sender_name, sender_type, message, is_solution, created_at""",
                (ticket_row['id'], t_num, str(request.user_id), msg_text, new_status in ('resolved', 'closed')),
            )
            closing_msg = _format_support_message(cursor.fetchone(), t_num)
        elif new_status == 'in_progress' and (ticket_row.get('status') or '').lower() in ('open', 'unassigned', 'assigned'):
            agent_label = updated.get('assigned_to') or 'Support Member'
            msg_text = f"Hello {updated.get('customer_name')}, {agent_label} has accepted Ticket #{t_num} and is ready to help you."
            cursor.execute(
                f"""INSERT INTO support_messages (ticket_id, ticket_number, sender_id, sender_name, sender_type, message)
                    VALUES ({PH}, {PH}, {PH}, {PH}, 'agent', {PH})
                    RETURNING id, ticket_id, ticket_number, sender_id, sender_name, sender_type, message, is_solution, created_at""",
                (ticket_row['id'], t_num, str(request.user_id), agent_label, msg_text),
            )
            closing_msg = _format_support_message(cursor.fetchone(), t_num)

    if closing_msg:
        _emit_support_socket('support:new_message', t_num, {'ticket_id': t_num, 'message': closing_msg})
    _emit_support_socket('support:status_changed', t_num, {
        'ticket_id': t_num,
        'status': new_status,
        'assigned_to': updated.get('assigned_to'),
    })
    uid = ticket_row.get('user_id')
    if uid and new_status in ('resolved', 'closed', 'expired', 'in_progress'):
        try:
            if new_status in ('resolved', 'closed'):
                f_title, f_body = f'Ticket #{t_num} Resolved & Closed', 'Your query is resolved and this ticket is closed. Raise another ticket if you have any other query.'
            elif new_status == 'expired':
                f_title, f_body = f'Session Expired (#{t_num})', 'Your 24-hour support session has expired. Please raise a new ticket.'
            else:
                f_title, f_body = f'Support Connected (#{t_num})', f"{updated.get('assigned_to') or 'A support member'} accepted your ticket. You can now chat live."
            send_fcm_to_user(str(uid), f_title, f_body, data={'type': 'support_chat', 'ticket_id': t_num, 'status': new_status})
        except Exception:
            pass
    return jsonify({'success': True, 'ticket': updated}), 200


# ========================================
# FEEDBACK / REVIEWS API (public form on /feedback.html)
# ========================================

@app.route('/api/feedback', methods=['POST'])
@rate_limit('5 per minute')
def submit_feedback():
    """Save a feedback / review form submission and email it to support."""
    data = request.get_json(silent=True) or {}

    # Validate / coerce
    try:
        rating = int(data.get('rating') or 0)
    except (TypeError, ValueError):
        rating = 0
    if rating < 1 or rating > 5:
        return jsonify({'success': False, 'message': 'Rating must be between 1 and 5'}), 400

    name = (data.get('name') or '').strip()
    email = (data.get('email') or '').strip()
    message = (data.get('message') or '').strip()
    role = (data.get('role') or '').strip()[:40]
    city = (data.get('city') or '').strip()[:80]
    topic = (data.get('topic') or 'General').strip()[:60]
    consent_public = bool(data.get('consent'))

    if not name or not email or not message:
        return jsonify({'success': False, 'message': 'Name, email and message are required'}), 400
    if '@' not in email or len(email) > 200:
        return jsonify({'success': False, 'message': 'Valid email required'}), 400
    if len(name) > 120:
        return jsonify({'success': False, 'message': 'Name too long'}), 400
    if len(message) > 5000:
        return jsonify({'success': False, 'message': 'Message too long (max 5000 chars)'}), 400

    # Optional auth
    user_id = None
    auth_header = request.headers.get('Authorization', '')
    if auth_header.startswith('Bearer '):
        token = auth_header[7:]
        if token:
            try:
                with get_db() as (cursor, conn):
                    cursor.execute(f'SELECT id FROM users WHERE session_token = {PH}', (token,))
                    row = cursor.fetchone()
                    if row:
                        user_id = dict_from_row(row)['id']
            except Exception:
                pass

    ip_addr = (request.headers.get('X-Forwarded-For') or request.remote_addr or '')[:64]
    user_agent = (request.headers.get('User-Agent') or '')[:255]
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()

    # Save to DB
    feedback_id = None
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                INSERT INTO feedback (rating, role, name, city, email, topic, message,
                                      consent_public, user_id, ip_address, user_agent,
                                      status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                RETURNING id
            ''', (rating, role, name, city, email, topic, message,
                  consent_public, user_id, ip_addr, user_agent, 'pending', now))
            row = cursor.fetchone()
            if row:
                feedback_id = dict_from_row(row).get('id')
    except Exception as e:
        print(f"[feedback] DB insert error: {e}")
        # Don't bail — still try email so the message isn't lost

    # Email notification to support
    email_sent = False
    if config.SENDGRID_API_KEY:
        try:
            from sendgrid import SendGridAPIClient
            from sendgrid.helpers.mail import Mail
            stars = '★' * rating + '☆' * (5 - rating)
            safe_msg = (message
                        .replace('&', '&amp;')
                        .replace('<', '&lt;')
                        .replace('>', '&gt;')
                        .replace('\n', '<br>'))
            html = f'''
                <h2>New Workmate4u Feedback</h2>
                <p><strong>Rating:</strong> {stars} ({rating}/5)<br>
                   <strong>Role:</strong> {role or '-'}<br>
                   <strong>Topic:</strong> {topic}<br>
                   <strong>Name:</strong> {name}<br>
                   <strong>City:</strong> {city or '-'}<br>
                   <strong>Email:</strong> <a href="mailto:{email}">{email}</a><br>
                   <strong>Public review consent:</strong> {'Yes' if consent_public else 'No'}<br>
                   <strong>User ID:</strong> {user_id or 'guest'}<br>
                   <strong>IP:</strong> {ip_addr or '-'}<br>
                   <strong>Submitted:</strong> {now}</p>
                <hr>
                <p style="white-space:pre-wrap; font-size:1.02rem; line-height:1.6;">{safe_msg}</p>
                <hr>
                <p style="color:#64748b;font-size:0.85rem;">Feedback ID: {feedback_id or 'n/a'}</p>
            '''
            subject = f'[Feedback {rating}★] {topic} - {name}'
            mail = Mail(
                from_email=config.FROM_EMAIL,
                to_emails='info@workmate4u.com',
                subject=subject,
                html_content=html
            )
            mail.reply_to = email  # so admin can hit Reply
            sg = SendGridAPIClient(config.SENDGRID_API_KEY)
            sg.send(mail)
            email_sent = True
        except Exception as e:
            print(f"[feedback] SendGrid error: {e}")
    else:
        print(f"[feedback] SendGrid not configured — feedback {feedback_id} saved to DB only")

    return jsonify({
        'success': True,
        'message': 'Thanks! Your feedback has been received.',
        'id': feedback_id,
        'emailed': email_sent
    }), 200


@app.route('/api/admin/feedback', methods=['GET'])
@require_admin
def get_feedback_list():
    """Admin: list all feedback submissions."""
    try:
        with get_db() as (cursor, conn):
            cursor.execute('SELECT * FROM feedback ORDER BY created_at DESC LIMIT 200')
            rows = [dict_from_row(r) for r in cursor.fetchall()]
        return jsonify({'success': True, 'feedback': rows}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


# ========================================
# NOTIFICATIONS API
# ========================================

@app.route('/api/notifications', methods=['GET'])
@require_auth
def get_notifications():
    """Get notifications for current user"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT n.*, t.title as task_title, t.status as task_status
                FROM notifications n
                LEFT JOIN tasks t ON n.task_id = t.id
                WHERE n.user_id = {PH}
                  AND NOT (
                    n.notification_type IN ('task_matched', 'matched_task', 'skill_matched', 'nearby_task', 'task_posted', 'new_task')
                    AND t.status IS NOT NULL
                    AND t.status != 'active'
                  )
                ORDER BY n.created_at DESC
                LIMIT 50
            ''', (request.user_id,))
            
            rows = cursor.fetchall()
            notifications = []
            for row in rows:
                n = dict_from_row(row)
                # Flask 3.0 serialises datetime as RFC 7231 ("Thu, 11 Jul 2024 10:35:42 GMT")
                # which Dart's DateTime.tryParse cannot handle.  Convert to ISO 8601 explicitly.
                for field in ('created_at', 'read_at'):
                    val = n.get(field)
                    if hasattr(val, 'isoformat'):
                        # psycopg2 returns naive datetimes for TIMESTAMP columns;
                        # the column stores UTC values, so attach the UTC marker.
                        if getattr(val, 'tzinfo', None) is None:
                            import datetime as _dt
                            val = val.replace(tzinfo=_dt.timezone.utc)
                        n[field] = val.isoformat()
                notifications.append(n)
            
            return jsonify({
                'success': True,
                'notifications': notifications,
                'count': len(notifications)
            }), 200
    
    except Exception as e:
        print(f"❌ Error fetching notifications: {e}")
        return jsonify({'success': False, 'message': f'Error fetching notifications: {str(e)}'}), 500


@app.route('/api/notifications/<int:notification_id>/read', methods=['POST'])
@require_auth
def mark_notification_read(notification_id):
    """Mark notification as read"""
    try:
        with get_db() as (cursor, conn):
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(f'''
                UPDATE notifications 
                SET status = 'read', read_at = {PH}
                WHERE id = {PH} AND user_id = {PH}
            ''', (now, notification_id, request.user_id))
            
            return jsonify({
                'success': True,
                'message': 'Notification marked as read'
            }), 200
    
    except Exception as e:
        print(f"❌ Error marking notification as read: {e}")
        return jsonify({'success': False, 'message': f'Error: {str(e)}'}), 500


@app.route('/api/notifications/<int:notification_id>', methods=['DELETE'])
@require_auth
def delete_notification(notification_id):
    """Delete notification"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                DELETE FROM notifications 
                WHERE id = {PH} AND user_id = {PH}
            ''', (notification_id, request.user_id))
            
            return jsonify({
                'success': True,
                'message': 'Notification deleted'
            }), 200
    
    except Exception as e:
        print(f"❌ Error deleting notification: {e}")
        return jsonify({'success': False, 'message': f'Error: {str(e)}'}), 500


@app.route('/api/notifications/clear-all', methods=['DELETE'])
@require_auth
def clear_all_notifications():
    """Delete all notifications for current user"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'DELETE FROM notifications WHERE user_id = {PH}', (request.user_id,))
            deleted = cursor.rowcount
            conn.commit()
            
            return jsonify({
                'success': True,
                'message': f'{deleted} notifications cleared'
            }), 200
    
    except Exception as e:
        print(f"❌ Error clearing all notifications: {e}")
        return jsonify({'success': False, 'message': f'Error: {str(e)}'}), 500


@app.route('/api/notifications/clear-task/<int:task_id>', methods=['POST'])
@require_auth
def clear_task_notifications(task_id):
    """Clear notifications for a completed task"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                DELETE FROM notifications 
                WHERE task_id = {PH} AND user_id = {PH}
            ''', (task_id, request.user_id))
            
            return jsonify({
                'success': True,
                'message': 'Task notifications cleared'
            }), 200
    
    except Exception as e:
        print(f"❌ Error clearing notifications: {e}")
        return jsonify({'success': False, 'message': f'Error: {str(e)}'}), 500


# ========================================
# PLATFORM SETTLEMENTS (Bank Payouts)
# ========================================

@app.route('/api/admin/bank-details', methods=['POST'])
@require_admin
def update_bank_details():
    """Update company bank details for settlements"""
    try:
        # Only admin can update bank details (user_id = 1)
        
        data = request.get_json()
        account_number = data.get('account_number', '').strip()
        ifsc_code = data.get('ifsc_code', '').strip()
        account_holder_name = data.get('account_holder_name', 'TaskEarn Platform').strip()
        bank_name = data.get('bank_name', '').strip()
        
        if not account_number or not ifsc_code:
            return jsonify({'success': False, 'message': 'Account number and IFSC code required'}), 400
        
        with get_db() as (cursor, conn):
            # Check if bank details exist
            cursor.execute('SELECT id FROM company_bank_details LIMIT 1')
            existing = cursor.fetchone()
            
            now = datetime.datetime.now()
            now_str = now.strftime('%Y-%m-%d %H:%M:%S')
            
            if existing:
                # Update existing
                cursor.execute(f'''
                    UPDATE company_bank_details 
                    SET account_number = {PH}, 
                        ifsc_code = {PH}, 
                        account_holder_name = {PH},
                        bank_name = {PH},
                        updated_at = {PH}
                    WHERE id = {PH}
                ''', (account_number, ifsc_code, account_holder_name, bank_name, now_str, existing['id'] if isinstance(existing, dict) else existing[0]))
            else:
                # Insert new
                cursor.execute(f'''
                    INSERT INTO company_bank_details 
                    (account_number, ifsc_code, account_holder_name, bank_name, is_active, created_at, updated_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, 1, {PH}, {PH})
                ''', (account_number, ifsc_code, account_holder_name, bank_name, now_str, now_str))
            
            return jsonify({
                'success': True,
                'message': 'Bank details updated successfully',
                'account_last4': account_number[-4:] if len(account_number) >= 4 else account_number
            }), 200
    
    except Exception as e:
        print(f"❌ Error updating bank details: {e}")
        return jsonify({'success': False, 'message': f'Error: {str(e)}'}), 500


@app.route('/api/admin/bank-details', methods=['GET'])
@require_admin
def get_bank_details():
    """Get company bank details (masked)"""
    try:
        
        with get_db() as (cursor, conn):
            cursor.execute('SELECT * FROM company_bank_details WHERE is_active = TRUE LIMIT 1')
            details = cursor.fetchone()
            
            if not details:
                return jsonify({'success': False, 'message': 'No bank details configured'}), 404
            
            details_dict = dict_from_row(details)
            # Mask account number
            account_number = details_dict['account_number']
            masked_account = '*' * (len(account_number) - 4) + account_number[-4:]
            
            return jsonify({
                'success': True,
                'account_number': masked_account,
                'account_last4': account_number[-4:],
                'ifsc_code': details_dict['ifsc_code'],
                'account_holder_name': details_dict.get('account_holder_name', 'TaskEarn Platform'),
                'bank_name': details_dict.get('bank_name', ''),
                'is_active': details_dict['is_active']
            }), 200
    
    except Exception as e:
        print(f"❌ Error getting bank details: {e}")
        return jsonify({'success': False, 'message': f'Error: {str(e)}'}), 500


# ========================================
# RAZORPAY PAYOUTS INTEGRATION
# ========================================

def send_to_razorpay_upi(amount_in_paise, upi_handle="taskern"):
    """Send platform income to Razorpay UPI address (razorpay.me/@taskern)"""
    try:
        import requests
        
        get_razorpay_client_and_key()
        if not config.RAZORPAY_KEY_ID or not config.RAZORPAY_KEY_SECRET:
            print("⚠️  Razorpay keys not configured for UPI transfer")
            return {
                'success': False,
                'message': 'Razorpay keys not configured',
                'transfer_id': None
            }
        
        # Razorpay API for creating payouts to UPI
        url = 'https://api.razorpay.com/v1/payouts'
        auth = (config.RAZORPAY_KEY_ID, config.RAZORPAY_KEY_SECRET)
        
        # Create payout to UPI address
        payout_data = {
            'account_number': f'taskern',  # UPI handle
            'fund_account_id': f'razorpay.me/{upi_handle}',
            'amount': int(amount_in_paise),  # Amount in paise
            'currency': 'INR',
            'mode': 'UPI',
            'purpose': 'settlement',
            'description': f'TaskEarn Platform Settlement - ₹{amount_in_paise/100:.2f} to Razorpay UPI',
            'notes': {
                'project': 'TaskEarn',
                'type': 'platform_settlement',
                'recipient': 'razorpay.me/@taskern'
            }
        }
        
        print(f"💸 Sending ₹{amount_in_paise/100:.2f} to Razorpay UPI (@{upi_handle})...")
        payout_response = requests.post(url, json=payout_data, auth=auth, timeout=10)
        
        if payout_response.status_code not in [200, 201]:
            print(f"⚠️  UPI transfer response: {payout_response.status_code}")
            print(f"   Response: {payout_response.text}")
            # Try alternative: Create payment request link
            return create_razorpay_payment_link(amount_in_paise, upi_handle)
        
        payout = payout_response.json()
        transfer_id = payout.get('id')
        
        print(f"✅ UPI TRANSFER INITIATED!")
        print(f"   Transfer ID: {transfer_id}")
        print(f"   Amount: ₹{amount_in_paise/100:.2f}")
        print(f"   To: razorpay.me/@{upi_handle}")
        print(f"   Status: {payout.get('status')}")
        
        return {
            'success': True,
            'message': 'UPI transfer initiated successfully',
            'transfer_id': transfer_id,
            'transfer_status': payout.get('status'),
            'amount': amount_in_paise / 100,
            'recipient': f'razorpay.me/@{upi_handle}'
        }
        
    except requests.exceptions.RequestException as e:
        print(f"❌ Network error sending to UPI: {e}")
        return {
            'success': False,
            'message': f'Network error: {str(e)}',
            'transfer_id': None
        }
    except Exception as e:
        print(f"❌ Error sending to UPI: {e}")
        import traceback
        traceback.print_exc()
        return {
            'success': False,
            'message': f'Error: {str(e)}',
            'transfer_id': None
        }


def create_razorpay_payment_link(amount_in_paise, upi_handle):
    """Fallback: Create Razorpay Payment Link for UPI address"""
    try:
        import requests
        
        get_razorpay_client_and_key()
        url = 'https://api.razorpay.com/v1/payment_links'
        auth = (config.RAZORPAY_KEY_ID, config.RAZORPAY_KEY_SECRET)
        
        # Create payment link
        link_data = {
            'amount': int(amount_in_paise),
            'currency': 'INR',
            'accept_partial': False,
            'first_min_partial_amount': int(amount_in_paise),
            'reference_id': f'taskern-{int(time.time())}',
            'description': f'TaskEarn Platform Settlement to {upi_handle}',
            'customer_notify': 1,
            'notify': {
                'sms': False,
                'email': False
            },
            'reminder_enable': False,
            'notes': {
                'project': 'TaskEarn',
                'recipient_upi': f'razorpay.me/@{upi_handle}'
            }
        }
        
        print(f"🔗 Creating Razorpay Payment Link for ₹{amount_in_paise/100:.2f}...")
        link_response = requests.post(url, json=link_data, auth=auth, timeout=10)
        
        if link_response.status_code not in [200, 201]:
            print(f"⚠️  Payment Link creation failed: {link_response.status_code}")
            return {
                'success': False,
                'message': f'Payment link creation failed',
                'transfer_id': None
            }
        
        link = link_response.json()
        link_id = link.get('id')
        
        print(f"✅ PAYMENT LINK CREATED!")
        print(f"   Link ID: {link_id}")
        print(f"   Short URL: {link.get('short_url')}")
        
        return {
            'success': True,
            'message': 'Payment link created',
            'transfer_id': link_id,
            'payment_link': link.get('short_url'),
            'amount': amount_in_paise / 100
        }
        
    except Exception as e:
        print(f"❌ Error creating payment link: {e}")
        return {
            'success': False,
            'message': f'Error: {str(e)}',
            'transfer_id': None
        }


def create_razorpay_payout(amount_in_paise, account_number, ifsc_code, account_holder_name):
    """Create a payout using RazorpayX Payouts API
    
    Flow: Create Contact → Create Fund Account → Create Payout
    Requires: RazorpayX activated, RAZORPAYX_ACCOUNT_NUMBER env var set
    """
    try:
        import requests
        
        get_razorpay_client_and_key()
        if not config.RAZORPAY_KEY_ID or not config.RAZORPAY_KEY_SECRET:
            return {'success': False, 'message': 'Razorpay keys not configured', 'payout_id': None}
        
        if not config.RAZORPAYX_ACCOUNT_NUMBER:
            return {'success': False, 'message': 'RazorpayX account number not configured. Set RAZORPAYX_ACCOUNT_NUMBER env var.', 'payout_id': None}
        
        auth = (config.RAZORPAY_KEY_ID, config.RAZORPAY_KEY_SECRET)
        headers = {'Content-Type': 'application/json'}
        
        # Step 1: Create contact
        contact_data = {
            'name': account_holder_name,
            'type': 'customer',
            'reference_id': f'taskearn_{account_number[-4:]}_{int(time.time())}',
            'notes': {
                'platform': 'TaskEarn'
            }
        }
        
        print(f"📨 Step 1: Creating RazorpayX contact...")
        contact_resp = requests.post(
            'https://api.razorpay.com/v1/contacts',
            json=contact_data, auth=auth, headers=headers, timeout=15
        )
        
        if contact_resp.status_code not in [200, 201]:
            error_msg = contact_resp.text
            print(f"❌ Contact creation failed: {contact_resp.status_code} - {error_msg}")
            return {'success': False, 'message': f'Contact creation failed: {error_msg}', 'payout_id': None}
        
        contact_id = contact_resp.json().get('id')
        if not contact_id:
            return {'success': False, 'message': 'Contact created but no ID returned', 'payout_id': None}
        
        print(f"✅ Contact created: {contact_id}")
        
        # Step 2: Create fund account (bank account linked to contact)
        fund_data = {
            'contact_id': contact_id,
            'account_type': 'bank_account',
            'bank_account': {
                'name': account_holder_name,
                'ifsc': ifsc_code,
                'account_number': account_number
            }
        }
        
        print(f"📨 Step 2: Creating fund account for ****{account_number[-4:]} ({ifsc_code})...")
        fund_resp = requests.post(
            'https://api.razorpay.com/v1/fund_accounts',
            json=fund_data, auth=auth, headers=headers, timeout=15
        )
        
        if fund_resp.status_code not in [200, 201]:
            error_msg = fund_resp.text
            print(f"❌ Fund account creation failed: {fund_resp.status_code} - {error_msg}")
            return {'success': False, 'message': f'Fund account creation failed: {error_msg}', 'payout_id': None}
        
        fund_account_id = fund_resp.json().get('id')
        if not fund_account_id:
            return {'success': False, 'message': 'Fund account created but no ID returned', 'payout_id': None}
        
        print(f"✅ Fund account created: {fund_account_id}")
        
        # Step 3: Create payout
        payout_data = {
            'account_number': config.RAZORPAYX_ACCOUNT_NUMBER,  # YOUR RazorpayX business account number
            'fund_account_id': fund_account_id,
            'amount': int(amount_in_paise),
            'currency': 'INR',
            'mode': 'IMPS',  # IMPS for faster transfer (instant), NEFT for batched
            'purpose': 'payout',
            'queue_if_low_balance': True,
            'reference_id': f'wd_{int(time.time())}',
            'narration': f'TaskEarn Withdrawal',
            'notes': {
                'platform': 'TaskEarn',
                'type': 'user_withdrawal'
            }
        }
        
        print(f"💸 Step 3: Creating payout of ₹{amount_in_paise/100:.2f}...")
        payout_resp = requests.post(
            'https://api.razorpay.com/v1/payouts',
            json=payout_data, auth=auth, headers=headers, timeout=15
        )
        
        if payout_resp.status_code not in [200, 201]:
            error_msg = payout_resp.text
            print(f"❌ Payout creation failed: {payout_resp.status_code} - {error_msg}")
            return {'success': False, 'message': f'Payout failed: {error_msg}', 'payout_id': None}
        
        payout = payout_resp.json()
        payout_id = payout.get('id')
        payout_status = payout.get('status', 'processing')
        
        print(f"✅ PAYOUT CREATED SUCCESSFULLY!")
        print(f"   Payout ID: {payout_id}")
        print(f"   Amount: ₹{amount_in_paise/100:.2f}")
        print(f"   Bank: {ifsc_code} ****{account_number[-4:]}")
        print(f"   Status: {payout_status}")
        print(f"   Mode: IMPS")
        
        return {
            'success': True,
            'message': 'Payout created successfully',
            'payout_id': payout_id,
            'payout_status': payout_status,
            'amount': amount_in_paise / 100
        }
        
    except requests.exceptions.RequestException as e:
        print(f"❌ Network error creating payout: {e}")
        return {'success': False, 'message': f'Network error: {str(e)}', 'payout_id': None}
    except Exception as e:
        print(f"❌ Error creating Razorpay payout: {e}")
        import traceback
        traceback.print_exc()
        return {'success': False, 'message': f'Error: {str(e)}', 'payout_id': None}


@app.route('/api/admin/process-settlement', methods=['POST'])
@require_admin
def process_settlement():
    """Process platform settlement - transfer to bank account"""
    try:
        
        with get_db() as (cursor, conn):
            # Get bank details
            cursor.execute('SELECT * FROM company_bank_details WHERE is_active = TRUE LIMIT 1')
            bank_details = cursor.fetchone()
            
            if not bank_details:
                return jsonify({'success': False, 'message': 'Bank details not configured'}), 400
            
            # Get company wallet
            cursor.execute(f'SELECT balance FROM wallets WHERE user_id = {PH} LIMIT 1', ('1',))
            wallet = cursor.fetchone()
            company_balance = float(wallet[0]) if wallet else 0
            
            if company_balance <= 0:
                return jsonify({
                    'success': False, 
                    'message': 'No funds to settle',
                    'balance': company_balance
                }), 400
            
            # Get settlement summary for this period (24 hours or custom period)
            now = datetime.datetime.now()
            yesterday = now - datetime.timedelta(days=1)
            yesterday_str = yesterday.strftime('%Y-%m-%d %H:%M:%S')
            now_str = now.strftime('%Y-%m-%d %H:%M:%S')
            
            # Get income transactions from last 24 hours
            cursor.execute(f'''
                SELECT 
                    SUM(CASE WHEN transaction_type = 'commission' THEN amount ELSE 0 END) as helper_commission,
                    SUM(CASE WHEN transaction_type = 'platform_fee' THEN amount ELSE 0 END) as poster_fees
                FROM wallet_transactions
                WHERE user_id = {PH} AND created_at >= {PH}
                AND transaction_type IN ('commission', 'platform_fee')
            ''', ('1', yesterday_str,))
            
            income_summary = cursor.fetchone()
            helper_commission = float(income_summary[0] or 0) if income_summary else 0
            poster_fees = float(income_summary[1] or 0) if income_summary else 0
            total_income = helper_commission + poster_fees
            
            # Create settlement record
            settlement_date = now.strftime('%Y-%m-%d')
            settlement_date_str = now.strftime('%Y-%m-%d %H:%M:%S')
            bank_details_dict = dict_from_row(bank_details)
            
            cursor.execute(f'''
                INSERT INTO platform_settlements
                (settlement_date, period_start, period_end, total_income, helper_commission, 
                 poster_fees, amount_settled, razorpay_payout_id, status, bank_account_last4, created_at, updated_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (
                settlement_date,
                yesterday_str,
                now_str,
                total_income,
                helper_commission,
                poster_fees,
                total_income,
                'RAZORPAY_PAYOUT_PENDING',  # Will be updated when actually processed
                'initiated',
                bank_details_dict['account_number'][-4:] if bank_details_dict else 'XXXX',
                settlement_date_str,
                settlement_date_str
            ))
            
            print(f"💰 SETTLEMENT INITIATED")
            print(f"   Period: {yesterday_str} to {now_str}")
            print(f"   Helper Commission: ₹{helper_commission:.2f}")
            print(f"   Poster Fees: ₹{poster_fees:.2f}")
            print(f"   Amount to Transfer: ₹{total_income:.2f}")
            print(f"   Company Balance Before: ₹{company_balance:.2f}")
            
            # NOW: Call Razorpay Payouts API to transfer money to bank account
            amount_in_paise = int(total_income * 100)  # Convert rupees to paise
            payout_result = create_razorpay_payout(
                amount_in_paise,
                bank_details_dict['account_number'],
                bank_details_dict['ifsc_code'],
                bank_details_dict.get('account_holder_name', 'TaskEarn Platform')
            )
            
            # Update settlement record with payout result
            payout_id = payout_result.get('payout_id', 'RAZORPAY_PAYOUT_FAILED')
            payout_status = 'completed' if payout_result['success'] else 'failed'
            
            if payout_result['success']:
                print(f"✅ RAZORPAY PAYOUT SUCCESSFUL!")
                print(f"   Payout ID: {payout_id}")
                print(f"   Destination: {bank_details_dict['ifsc_code']} {bank_details_dict['account_number'][-4:]}")
            else:
                print(f"❌ RAZORPAY PAYOUT FAILED")
                print(f"   Reason: {payout_result.get('message', 'Unknown error')}")
            
            # Update the settlement record with payout info
            now_str = datetime.datetime.now().strftime('%Y-%m-%d %H:%M:%S')
            cursor.execute(f'''
                UPDATE platform_settlements 
                SET razorpay_payout_id = {PH}, 
                    status = {PH},
                    processed_at = {PH},
                    updated_at = {PH}
                WHERE settlement_date = {PH}
                ORDER BY id DESC LIMIT 1
            ''', (payout_id, payout_status, now_str, now_str, settlement_date))
            
            return jsonify({
                'success': payout_result['success'],
                'message': payout_result.get('message', 'Settlement processed'),
                'settlement_status': 'completed' if payout_result['success'] else 'failed',
                'period_start': yesterday_str,
                'period_end': now_str,
                'total_income': total_income,
                'helper_commission': helper_commission,
                'poster_fees': poster_fees,
                'amount_settled': total_income,
                'company_balance': company_balance,
                'bank_account_last4': bank_details_dict['account_number'][-4:] if bank_details_dict else 'XXXX',
                'razorpay_payout_id': payout_id,
                'payout_status': payout_result.get('payout_status', 'pending'),
                'payout_message': payout_result.get('message', '')
            }), 200 if payout_result['success'] else 400
    
    except Exception as e:
        print(f"❌ Error processing settlement: {e}")
        return jsonify({'success': False, 'message': f'Error: {str(e)}'}), 500


@app.route('/api/admin/settlements', methods=['GET'])
@require_admin
def get_settlements():
    """Get settlement history"""
    try:
        
        limit = request.args.get('limit', 30, type=int)
        offset = request.args.get('offset', 0, type=int)
        
        with get_db() as (cursor, conn):
            # Get total count
            cursor.execute('SELECT COUNT(*) as total FROM platform_settlements')
            total = cursor.fetchone()[0]
            
            # Get settlements
            cursor.execute(f'''
                SELECT * FROM platform_settlements
                ORDER BY settlement_date DESC, id DESC
                LIMIT {PH} OFFSET {PH}
            ''', (limit, offset))
            
            settlements = []
            for row in cursor.fetchall():
                settlement = dict_from_row(row)
                settlements.append({
                    'id': settlement['id'],
                    'date': settlement['settlement_date'],
                    'period_start': settlement['period_start'],
                    'period_end': settlement['period_end'],
                    'total_income': float(settlement['total_income']),
                    'helper_commission': float(settlement['helper_commission']),
                    'poster_fees': float(settlement['poster_fees']),
                    'amount_settled': float(settlement['amount_settled']),
                    'status': settlement['status'],
                    'bank_account_last4': settlement['bank_account_last4'],
                    'razorpay_payout_id': settlement['razorpay_payout_id'],
                    'processed_at': settlement['processed_at'],
                    'created_at': settlement['created_at']
                })
            
            return jsonify({
                'success': True,
                'settlements': settlements,
                'total': total,
                'limit': limit,
                'offset': offset
            }), 200
    
    except Exception as e:
        print(f"❌ Error getting settlements: {e}")
        return jsonify({'success': False, 'message': f'Error: {str(e)}'}), 500


@app.route('/api/admin/settlement-stats', methods=['GET'])
@require_admin
def get_settlement_stats():
    """Get settlement statistics"""
    try:
        
        with get_db() as (cursor, conn):
            # Get company wallet balance
            cursor.execute(f'SELECT balance FROM wallets WHERE user_id = {PH}', ('1',))
            wallet = cursor.fetchone()
            current_balance = float(wallet[0]) if wallet else 0
            
            # Get total settled amount
            cursor.execute('''
                SELECT SUM(amount_settled) as total_settled, COUNT(*) as settlement_count
                FROM platform_settlements
                WHERE status IN ('completed', 'initiated')
            ''')
            result = cursor.fetchone()
            total_settled = float(result[0] or 0) if result else 0
            settlement_count = result[1] if result else 0
            
            # Get stats for last 30 days
            thirty_days_ago = (datetime.datetime.now() - datetime.timedelta(days=30)).strftime('%Y-%m-%d')
            cursor.execute(f'''
                SELECT 
                    SUM(total_income) as income_30d,
                    SUM(helper_commission) as commission_30d,
                    SUM(poster_fees) as fees_30d
                FROM platform_settlements
                WHERE settlement_date >= {PH}
            ''', (thirty_days_ago,))
            
            stats_30d = cursor.fetchone()
            income_30d = float(stats_30d[0] or 0) if stats_30d else 0
            commission_30d = float(stats_30d[1] or 0) if stats_30d else 0
            fees_30d = float(stats_30d[2] or 0) if stats_30d else 0
            
            return jsonify({
                'success': True,
                'current_balance': current_balance,
                'total_settled': total_settled,
                'settlement_count': settlement_count,
                'income_30d': income_30d,
                'commission_30d': commission_30d,
                'fees_30d': fees_30d,
                'ready_for_settlement': current_balance
            }), 200
    
    except Exception as e:
        print(f"❌ Error getting settlement stats: {e}")
        return jsonify({'success': False, 'message': f'Error: {str(e)}'}), 500


@app.route('/api/admin/dashboard-stats', methods=['GET'])
@require_admin
def get_admin_dashboard_stats():
    """Get comprehensive admin dashboard statistics with real data"""
    try:
        # Mark stale active tasks as expired so admin sees correct status
        try:
            cleanup_old_tasks()
        except Exception:
            pass

        with get_db() as (cursor, conn):
            now = datetime.datetime.now(datetime.timezone.utc)
            thirty_days_ago = (now - datetime.timedelta(days=30)).isoformat()
            seven_days_ago = (now - datetime.timedelta(days=7)).isoformat()

            # Total users
            cursor.execute('SELECT COUNT(*) FROM users')
            total_users = cursor.fetchone()[0]

            # New users (30d)
            cursor.execute(f'SELECT COUNT(*) FROM users WHERE created_at >= {PH}', (thirty_days_ago,))
            new_users_30d = cursor.fetchone()[0]

            # Total tasks
            cursor.execute('SELECT COUNT(*) FROM tasks')
            total_tasks = cursor.fetchone()[0]

            # Active tasks
            cursor.execute(f"SELECT COUNT(*) FROM tasks WHERE status = 'active'")
            active_tasks = cursor.fetchone()[0]

            # Completed tasks
            cursor.execute(f"SELECT COUNT(*) FROM tasks WHERE status IN ('completed', 'paid')")
            completed_tasks = cursor.fetchone()[0]

            # Completion rate
            completion_rate = round((completed_tasks / total_tasks * 100), 1) if total_tasks > 0 else 0

            # Company wallet balance (total revenue)
            cursor.execute(f'SELECT balance FROM wallets WHERE user_id = {PH}', ('1',))
            wallet = cursor.fetchone()
            current_balance = float(wallet[0]) if wallet else 0

            # Total revenue earned (all time) - sum of commission + platform_fee
            cursor.execute(f"""
                SELECT COALESCE(SUM(amount), 0) FROM wallet_transactions
                WHERE user_id = {PH} AND transaction_type IN ('commission', 'platform_fee')
            """, ('1',))
            total_revenue = float(cursor.fetchone()[0])

            # Revenue last 30 days
            cursor.execute(f"""
                SELECT COALESCE(SUM(amount), 0) FROM wallet_transactions
                WHERE user_id = {PH} AND transaction_type IN ('commission', 'platform_fee')
                AND created_at >= {PH}
            """, ('1', thirty_days_ago))
            revenue_30d = float(cursor.fetchone()[0])

            # Commission vs Platform fee breakdown (30d)
            cursor.execute(f"""
                SELECT
                    COALESCE(SUM(CASE WHEN transaction_type = 'commission' THEN amount ELSE 0 END), 0) as commission_30d,
                    COALESCE(SUM(CASE WHEN transaction_type = 'platform_fee' THEN amount ELSE 0 END), 0) as fees_30d
                FROM wallet_transactions
                WHERE user_id = {PH} AND created_at >= {PH}
                AND transaction_type IN ('commission', 'platform_fee')
            """, ('1', thirty_days_ago))
            breakdown = cursor.fetchone()
            commission_30d = float(breakdown[0])
            fees_30d = float(breakdown[1])

            # Daily revenue for last 7 days
            daily_revenue = []
            for i in range(6, -1, -1):
                day_start = (now - datetime.timedelta(days=i)).replace(hour=0, minute=0, second=0).isoformat()
                day_end = (now - datetime.timedelta(days=i)).replace(hour=23, minute=59, second=59).isoformat()
                cursor.execute(f"""
                    SELECT COALESCE(SUM(amount), 0) FROM wallet_transactions
                    WHERE user_id = {PH} AND transaction_type IN ('commission', 'platform_fee')
                    AND created_at >= {PH} AND created_at <= {PH}
                """, ('1', day_start, day_end))
                day_amount = float(cursor.fetchone()[0])
                day_label = (now - datetime.timedelta(days=i)).strftime('%a')
                daily_revenue.append({'day': day_label, 'amount': day_amount})

            # Task category distribution
            cursor.execute("""
                SELECT category, COUNT(*) as cnt FROM tasks
                GROUP BY category ORDER BY cnt DESC LIMIT 10
            """)
            categories = [{'category': row[0] or 'other', 'count': row[1]} for row in cursor.fetchall()]

            # Recent tasks (10)
            cursor.execute(f"""
                SELECT t.id, t.title, t.price, t.status, t.category, t.created_at,
                       u.first_name || ' ' || u.last_name as poster_name
                FROM tasks t
                LEFT JOIN users u ON CAST(t.posted_by AS TEXT) = CAST(u.id AS TEXT)
                ORDER BY t.created_at DESC LIMIT 10
            """)
            recent_tasks = []
            for row in cursor.fetchall():
                r = dict_from_row(row) if hasattr(row, 'keys') else {
                    'id': row[0], 'title': row[1], 'price': float(row[2] or 0),
                    'status': row[3], 'category': row[4], 'created_at': row[5],
                    'poster_name': row[6] or 'Unknown'
                }
                recent_tasks.append(r)

            # Recent users (10)
            cursor.execute("""
                SELECT id, first_name, last_name, email, created_at, rating,
                       kyc_status, kyc_document_type, kyc_document_number, kyc_verified_at
                FROM users ORDER BY created_at DESC LIMIT 10
            """)
            recent_users = []
            for row in cursor.fetchall():
                r = dict_from_row(row) if hasattr(row, 'keys') else {
                    'id': row[0], 'first_name': row[1], 'last_name': row[2],
                    'email': row[3], 'created_at': row[4], 'rating': float(row[5] or 0),
                    'kyc_status': row[6] or 'none', 'kyc_document_type': row[7],
                    'kyc_document_number': row[8], 'kyc_verified_at': row[9]
                }
                recent_users.append(r)

            # Total settled
            cursor.execute("SELECT COALESCE(SUM(amount_settled), 0), COUNT(*) FROM platform_settlements WHERE status IN ('completed', 'initiated')")
            settle_row = cursor.fetchone()
            total_settled = float(settle_row[0])
            settlement_count = settle_row[1]

            return jsonify({
                'success': True,
                'total_users': total_users,
                'new_users_30d': new_users_30d,
                'total_tasks': total_tasks,
                'active_tasks': active_tasks,
                'completed_tasks': completed_tasks,
                'completion_rate': completion_rate,
                'current_balance': current_balance,
                'total_revenue': total_revenue,
                'revenue_30d': revenue_30d,
                'commission_30d': commission_30d,
                'fees_30d': fees_30d,
                'daily_revenue': daily_revenue,
                'categories': categories,
                'recent_tasks': recent_tasks,
                'recent_users': recent_users,
                'total_settled': total_settled,
                'settlement_count': settlement_count
            }), 200

    except Exception as e:
        print(f"❌ Error getting dashboard stats: {e}")
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': f'Error: {str(e)}'}), 500


# ========================================
# BANK DETAILS INITIALIZATION
# ========================================
def initialize_bank_details():
    """Initialize company bank details if not already set"""
    try:
        with get_db() as (cursor, conn):
            # Check if bank details already exist
            cursor.execute('SELECT id FROM company_bank_details WHERE is_active = TRUE LIMIT 1')
            existing = cursor.fetchone()
            
            if not existing:
                # Initialize with bank details from environment variables
                acct = os.environ.get('COMPANY_BANK_ACCOUNT', '')
                ifsc = os.environ.get('COMPANY_BANK_IFSC', '')
                holder = os.environ.get('COMPANY_BANK_HOLDER', 'TaskEarn Platform')
                bank = os.environ.get('COMPANY_BANK_NAME', 'Kotak Bank')
                if acct and ifsc:
                    now = datetime.datetime.now().strftime('%Y-%m-%d %H:%M:%S')
                    cursor.execute(f'''
                        INSERT INTO company_bank_details
                        (account_number, ifsc_code, account_holder_name, bank_name, is_active, created_at, updated_at)
                        VALUES ({PH}, {PH}, {PH}, {PH}, TRUE, {PH}, {PH})
                    ''', (acct, ifsc, holder, bank, now, now))
                    print(f"💾 Bank details initialized: {ifsc} ****{acct[-4:]}")
                else:
                    print("⚠️  COMPANY_BANK_ACCOUNT and COMPANY_BANK_IFSC env vars not set — skipping bank init")
            else:
                print("✅ Bank details already configured")
    except Exception as e:
        print(f"⚠️  Could not initialize bank details: {e}")

# Initialize bank details on startup
try:
    initialize_bank_details()
except Exception as e:
    print(f"⚠️  Bank details init failed: {e}")


# ========================================
# ADMIN AUDIT LOG HELPER
# ========================================

def log_admin_action(cursor, admin_id, action, resource_type, resource_id=None, details=None, ip_address=None):
    """Log an admin action to the audit trail"""
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    cursor.execute(f'''
        INSERT INTO admin_audit_log (admin_id, action, resource_type, resource_id, details, ip_address, created_at)
        VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
    ''', (admin_id, action, resource_type, str(resource_id) if resource_id else None, details, ip_address, now))


# ========================================
# ADMIN: AUDIT LOG API
# ========================================

@app.route('/api/admin/audit-log', methods=['GET'])
@require_admin
def get_audit_log():
    """Get admin audit log entries"""
    try:
        
        limit = min(int(request.args.get('limit', 50)), 200)
        offset = int(request.args.get('offset', 0))
        
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT * FROM admin_audit_log 
                ORDER BY created_at DESC 
                LIMIT {PH} OFFSET {PH}
            ''', (limit, offset))
            rows = cursor.fetchall()
            entries = [dict_from_row(row) for row in rows]
            
            cursor.execute('SELECT COUNT(*) as count FROM admin_audit_log')
            total = cursor.fetchone()[0]
        
        return jsonify({'success': True, 'entries': entries, 'total': total}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


# ========================================
# ADMIN: MANUAL REFUND
# ========================================

@app.route('/api/admin/refund', methods=['POST'])
@require_admin
def admin_manual_refund():
    """Admin manually credits a user's wallet"""
    try:
        
        data = request.get_json()
        target_user_id = data.get('user_id', '').strip()
        amount = float(data.get('amount', 0))
        reason = data.get('reason', '').strip()
        
        if not target_user_id or amount <= 0 or not reason:
            return jsonify({'success': False, 'message': 'user_id, positive amount, and reason are required'}), 400
        
        if amount > 50000:
            return jsonify({'success': False, 'message': 'Refund amount cannot exceed ₹50,000'}), 400
        
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        
        with get_db() as (cursor, conn):
            # Check user exists
            cursor.execute(f'SELECT id, name FROM users WHERE id = {PH}', (target_user_id,))
            user = cursor.fetchone()
            if not user:
                return jsonify({'success': False, 'message': 'User not found'}), 404
            
            # Update wallet balance
            cursor.execute(f'''
                UPDATE wallets SET balance = balance + {PH}, updated_at = {PH}
                WHERE user_id = {PH}
            ''', (amount, now, target_user_id))
            
            if cursor.rowcount == 0:
                return jsonify({'success': False, 'message': 'User wallet not found'}), 404
            
            # Get new balance
            cursor.execute(f'SELECT balance FROM wallets WHERE user_id = {PH}', (target_user_id,))
            new_balance = float(cursor.fetchone()[0])
            
            # Log transaction
            cursor.execute(f'''
                INSERT INTO wallet_transactions (user_id, wallet_id, type, amount, balance_after, description, status, created_at)
                SELECT {PH}, w.id, 'refund', {PH}, {PH}, {PH}, 'completed', {PH}
                FROM wallets w WHERE w.user_id = {PH}
            ''', (target_user_id, amount, new_balance, f'Admin refund: {reason}', now, target_user_id))
            
            # Audit log
            log_admin_action(cursor, request.user_id, 'refund', 'wallet', target_user_id,
                           f'Refunded ₹{amount} to user. Reason: {reason}', request.remote_addr)
        
        return jsonify({
            'success': True, 
            'message': f'₹{amount} refunded to user wallet',
            'new_balance': new_balance
        }), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


# ========================================
# ADMIN: TASK MODERATION
# ========================================

@app.route('/api/admin/tasks/<int:task_id>/hide', methods=['POST'])
@require_admin
def admin_hide_task(task_id):
    """Admin hides/removes an inappropriate task"""
    try:
        
        data = request.get_json() or {}
        reason = data.get('reason', 'Removed by admin').strip()
        
        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT id, title, status, posted_by FROM tasks WHERE id = {PH}', (task_id,))
            task = cursor.fetchone()
            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            
            old_status = task[2] if not hasattr(task, 'get') else task.get('status', '')
            
            # Set task to 'removed' status
            cursor.execute(f"UPDATE tasks SET status = 'removed' WHERE id = {PH}", (task_id,))
            
            # Audit log
            log_admin_action(cursor, request.user_id, 'hide_task', 'task', task_id,
                           f'Task hidden (was: {old_status}). Reason: {reason}', request.remote_addr)
        
        return jsonify({'success': True, 'message': 'Task hidden successfully'}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/admin/tasks/<int:task_id>/restore', methods=['POST'])
@require_admin
def admin_restore_task(task_id):
    """Admin restores a hidden task back to active"""
    try:
        
        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT id, status FROM tasks WHERE id = {PH}', (task_id,))
            task = cursor.fetchone()
            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            
            cursor.execute(f"UPDATE tasks SET status = 'active' WHERE id = {PH}", (task_id,))
            
            log_admin_action(cursor, request.user_id, 'restore_task', 'task', task_id,
                           'Task restored to active', request.remote_addr)
        
        return jsonify({'success': True, 'message': 'Task restored'}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


# ========================================
# ADMIN: ANALYTICS / DASHBOARD STATS
# ========================================

@app.route('/api/admin/analytics', methods=['GET'])
@require_admin
def admin_analytics():
    """Get platform analytics for admin dashboard"""
    try:
        # Mark stale active tasks as expired so analytics are accurate
        try:
            cleanup_old_tasks()
        except Exception:
            pass

        with get_db() as (cursor, conn):
            # Signups per day (last 30 days)
            cursor.execute('''
                SELECT DATE(joined_at) as day, COUNT(*) as count
                FROM users
                WHERE joined_at >= NOW() - INTERVAL '30 days'
                GROUP BY DATE(joined_at)
                ORDER BY day
            ''')
            signups = [{'day': str(r[0]), 'count': r[1]} for r in cursor.fetchall()]
            
            # Tasks per day (last 30 days)
            cursor.execute('''
                SELECT DATE(posted_at) as day, COUNT(*) as count
                FROM tasks
                WHERE posted_at >= NOW() - INTERVAL '30 days'
                GROUP BY DATE(posted_at)
                ORDER BY day
            ''')
            tasks_daily = [{'day': str(r[0]), 'count': r[1]} for r in cursor.fetchall()]
            
            # Tasks by category
            cursor.execute('''
                SELECT category, COUNT(*) as count
                FROM tasks
                GROUP BY category
                ORDER BY count DESC
                LIMIT 10
            ''')
            categories = [{'category': r[0], 'count': r[1]} for r in cursor.fetchall()]
            
            # Revenue last 30 days (commission + poster fees)
            cursor.execute('''
                SELECT COALESCE(SUM(amount), 0) as total
                FROM wallet_transactions
                WHERE user_id = '1'
                  AND type IN ('commission', 'platform_fee')
                  AND created_at >= NOW() - INTERVAL '30 days'
            ''')
            revenue_30d = float(cursor.fetchone()[0])
            
            # Tasks by status
            cursor.execute('''
                SELECT status, COUNT(*) as count
                FROM tasks GROUP BY status ORDER BY count DESC
            ''')
            tasks_by_status = [{'status': r[0], 'count': r[1]} for r in cursor.fetchall()]
            
            # Top earners (aggregated across role wallets so users never appear twice)
            cursor.execute('''
                SELECT u.id, u.name,
                       COALESCE(SUM(w.total_earned), 0) AS total_earned,
                       COALESCE(SUM(w.balance), 0) AS balance
                FROM users u JOIN wallets w ON u.id = w.user_id
                GROUP BY u.id, u.name
                ORDER BY total_earned DESC
                LIMIT 10
            ''')
            top_earners = [{'id': r[0], 'name': r[1], 'total_earned': float(r[2] or 0), 'balance': float(r[3] or 0)} for r in cursor.fetchall()]
        
        return jsonify({
            'success': True,
            'signups_daily': signups,
            'tasks_daily': tasks_daily,
            'categories': categories,
            'revenue_30d': revenue_30d,
            'tasks_by_status': tasks_by_status,
            'top_earners': top_earners
        }), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


# ========================================
# ADMIN: USER MANAGEMENT (Suspend/Ban/Delete)
# ========================================

@app.route('/api/admin/users/<user_id>/suspend', methods=['POST'])
@require_admin
def admin_suspend_user(user_id):
    """Admin suspends a user (with optional duration)"""
    try:
        _ensure_suspension_columns()
        data = request.get_json() or {}
        reason = data.get('reason', 'Suspended by admin').strip()
        duration_hours = data.get('duration_hours')  # None = indefinite

        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        suspended_until = None
        if duration_hours:
            suspended_until = (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=int(duration_hours))).isoformat()

        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT id, name FROM users WHERE id = {PH}', (user_id,))
            user = cursor.fetchone()
            if not user:
                return jsonify({'success': False, 'message': 'User not found'}), 404

            cursor.execute(f'''
                UPDATE users SET is_suspended = {PH}, suspension_reason = {PH},
                    suspended_at = {PH}, suspended_until = {PH}
                WHERE id = {PH}
            ''', (True, reason, now, suspended_until, user_id))

            # Send notification to user
            import json
            notif_msg = f'Your account has been suspended by admin. Reason: {reason}'
            if suspended_until:
                notif_msg += f' (until {datetime.datetime.fromisoformat(suspended_until).strftime("%b %d, %I:%M %p")} UTC)'
            cursor.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (user_id, 'account_suspended', 'Account Suspended ⛔',
                  notif_msg, 'unread', json.dumps({'type': 'system', 'reason': reason}), now))

            log_admin_action(cursor, request.user_id, 'suspend_user', 'user', user_id,
                           f'Suspended. Reason: {reason}. Duration: {duration_hours or "indefinite"}h', request.remote_addr)

        # Send email notification
        try:
            notify_account_suspended_email(user_id, reason)
        except Exception:
            pass

        return jsonify({'success': True, 'message': f'User {user_id} suspended'}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/admin/users/<user_id>/unsuspend', methods=['POST'])
@require_admin
def admin_unsuspend_user(user_id):
    """Admin unsuspends a user"""
    try:
        _ensure_suspension_columns()
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()

        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT id, name FROM users WHERE id = {PH}', (user_id,))
            user = cursor.fetchone()
            if not user:
                return jsonify({'success': False, 'message': 'User not found'}), 404

            cursor.execute(f'''
                UPDATE users SET is_suspended = {PH}, suspension_reason = {PH},
                    suspended_at = {PH}, suspended_until = {PH}
                WHERE id = {PH}
            ''', (False, None, None, None, user_id))

            import json
            cursor.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (user_id, 'account_restored', 'Account Restored! ✅',
                  'Your account suspension has been lifted by admin. You can now accept tasks again.',
                  'unread', json.dumps({'type': 'system'}), now))

            log_admin_action(cursor, request.user_id, 'unsuspend_user', 'user', user_id,
                           'User unsuspended by admin', request.remote_addr)

        return jsonify({'success': True, 'message': f'User {user_id} unsuspended'}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/admin/users/<user_id>/ban', methods=['POST'])
@require_admin
def admin_ban_user(user_id):
    """Admin permanently bans a user (blocks login + all actions)"""
    try:
        _ensure_suspension_columns()
        data = request.get_json() or {}
        reason = data.get('reason', 'Banned by admin').strip()
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()

        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT id, name FROM users WHERE id = {PH}', (user_id,))
            user = cursor.fetchone()
            if not user:
                return jsonify({'success': False, 'message': 'User not found'}), 404

            cursor.execute(f'''
                UPDATE users SET is_banned = {PH}, banned_reason = {PH}, banned_at = {PH},
                    is_suspended = {PH}, suspension_reason = {PH}, session_token = {PH}
                WHERE id = {PH}
            ''', (True, reason, now, True, f'Banned: {reason}', None, user_id))

            import json
            cursor.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (user_id, 'account_banned', 'Account Permanently Banned 🚫',
                  f'Your account has been permanently banned. Reason: {reason}. Contact support if you believe this is an error.',
                  'unread', json.dumps({'type': 'system', 'reason': reason}), now))

            log_admin_action(cursor, request.user_id, 'ban_user', 'user', user_id,
                           f'Permanently banned. Reason: {reason}', request.remote_addr)

        return jsonify({'success': True, 'message': f'User {user_id} permanently banned'}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/admin/users/<user_id>/unban', methods=['POST'])
@require_admin
def admin_unban_user(user_id):
    """Admin lifts a permanent ban"""
    try:
        _ensure_suspension_columns()
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()

        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT id, name FROM users WHERE id = {PH}', (user_id,))
            user = cursor.fetchone()
            if not user:
                return jsonify({'success': False, 'message': 'User not found'}), 404

            cursor.execute(f'''
                UPDATE users SET is_banned = {PH}, banned_reason = {PH}, banned_at = {PH},
                    is_suspended = {PH}, suspension_reason = {PH}
                WHERE id = {PH}
            ''', (False, None, None, False, None, user_id))

            import json
            cursor.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (user_id, 'account_restored', 'Account Restored! ✅',
                  'Your account ban has been lifted. You can now use the platform again.',
                  'unread', json.dumps({'type': 'system'}), now))

            log_admin_action(cursor, request.user_id, 'unban_user', 'user', user_id,
                           'Ban lifted by admin', request.remote_addr)

        return jsonify({'success': True, 'message': f'User {user_id} unbanned'}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


def _purge_user_records(cursor, uid: str):
    """Delete a user's dependent records in FK-safe order across legacy, store, escrow, and role-profile tables."""
    uid = str(uid)
    sp_idx = 0

    def _safe_exec(sql, params=()):
        nonlocal sp_idx
        sp_idx += 1
        sp = f'sp_del_{sp_idx}'
        try:
            cursor.execute(f'SAVEPOINT {sp}')
            cursor.execute(sql, params)
            cursor.execute(f'RELEASE SAVEPOINT {sp}')
        except Exception as _se:
            print(f'[DELETE ACCOUNT] skipping statement: {_se}')
            try:
                cursor.execute(f'ROLLBACK TO SAVEPOINT {sp}')
            except Exception:
                pass

    user_task_ids_sub = f'(SELECT id FROM tasks WHERE posted_by = {PH})'
    user_store_ids_sub = f'(SELECT id FROM partner_stores WHERE owner_partner_id = {PH})'

    # Nullable task references from third-party rows
    _safe_exec(f'UPDATE notifications SET task_id = NULL WHERE task_id IN {user_task_ids_sub}', (uid,))
    _safe_exec(f'UPDATE wallet_transactions SET task_id = NULL WHERE task_id IN {user_task_ids_sub}', (uid,))

    # Task & Store order ledger children
    _safe_exec(
        f'DELETE FROM task_escrow WHERE poster_id = {PH} OR partner_id = {PH} OR store_id IN {user_store_ids_sub} OR task_id IN {user_task_ids_sub}',
        (uid, uid, uid, uid),
    )
    _safe_exec(
        f'DELETE FROM store_orders WHERE store_id IN {user_store_ids_sub} OR task_id IN {user_task_ids_sub}',
        (uid, uid),
    )
    _safe_exec(f'DELETE FROM store_products WHERE store_id IN {user_store_ids_sub}', (uid,))
    _safe_exec(f'DELETE FROM partner_stores WHERE owner_partner_id = {PH}', (uid,))

    # Verification & onboarding records
    _safe_exec(
        f'DELETE FROM onboarding_case_history WHERE case_id IN (SELECT id FROM onboarding_cases WHERE CAST(partner_user_id AS VARCHAR) = {PH})',
        (uid,),
    )
    for _onb_tbl in (
        'onboarding_verification_reports',
        'onboarding_appointments',
        'onboarding_case_assignments',
        'onboarding_document_verifications',
        'onboarding_verification_evidence',
        'onboarding_correction_requests',
        'onboarding_physical_verifications',
        'onboarding_notifications',
    ):
        _safe_exec(
            f'DELETE FROM {_onb_tbl} WHERE case_id IN (SELECT id FROM onboarding_cases WHERE CAST(partner_user_id AS VARCHAR) = {PH})',
            (uid,),
        )
    _safe_exec(f'DELETE FROM onboarding_cases WHERE CAST(partner_user_id AS VARCHAR) = {PH}', (uid,))
    _safe_exec(f'DELETE FROM partner_vehicles WHERE partner_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM vehicle_verification_requests WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM partner_skill_verifications WHERE partner_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM physical_onboarding_requests WHERE user_id = {PH}', (uid,))

    # Task child records (both directly by user and on user-posted tasks)
    _safe_exec(f'DELETE FROM chat_messages WHERE user_id = {PH} OR task_id IN {user_task_ids_sub}', (uid, uid))
    _safe_exec(f'DELETE FROM chat_messages WHERE sender_id = {PH} OR receiver_id = {PH}', (uid, uid))
    _safe_exec(f'DELETE FROM task_proofs WHERE user_id = {PH} OR task_id IN {user_task_ids_sub}', (uid, uid))
    _safe_exec(f'DELETE FROM helper_ratings WHERE rated_id = {PH} OR rater_id = {PH} OR task_id IN {user_task_ids_sub}', (uid, uid, uid))
    _safe_exec(f'DELETE FROM reviews WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM location_tracking WHERE user_id = {PH} OR task_id IN {user_task_ids_sub}', (uid, uid))
    _safe_exec(f'DELETE FROM payments WHERE poster_id = {PH} OR helper_id = {PH} OR task_id IN {user_task_ids_sub}', (uid, uid, uid))
    _safe_exec(f'DELETE FROM disputes WHERE filed_by = {PH} OR task_id IN {user_task_ids_sub}', (uid, uid))
    _safe_exec(f'DELETE FROM bookmarks WHERE user_id = {PH} OR task_id IN {user_task_ids_sub}', (uid, uid))
    _safe_exec(f'DELETE FROM user_reports WHERE reporter_id = {PH} OR reported_id = {PH} OR task_id IN {user_task_ids_sub}', (uid, uid, uid))
    _safe_exec(f'DELETE FROM user_blocks WHERE blocker_id = {PH} OR blocked_id = {PH}', (uid, uid))
    _safe_exec(f'DELETE FROM sos_alerts WHERE user_id = {PH} OR task_id IN {user_task_ids_sub}', (uid, uid))

    # Account, notifications, wallets, support & role profiles
    _safe_exec(f'DELETE FROM push_subscriptions WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM phone_otps WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM notifications WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM scheduled_tasks WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM password_resets WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM withdrawal_requests WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM wallet_transactions WHERE user_id = {PH} OR wallet_id IN (SELECT id FROM wallets WHERE user_id = {PH})', (uid, uid))
    _safe_exec(f'DELETE FROM wallets WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM referrals WHERE referrer_id = {PH} OR referred_id = {PH}', (uid, uid))
    _safe_exec(f'DELETE FROM contact_messages WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM kyc_documents WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM support_messages WHERE sender_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM support_tickets WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM poster_profiles WHERE user_id = {PH}', (uid,))
    _safe_exec(f'DELETE FROM partner_profiles WHERE user_id = {PH}', (uid,))

    # Unlink accepted tasks and delete user-posted tasks (posted_by is NOT NULL)
    _safe_exec(f'UPDATE tasks SET accepted_by = NULL WHERE accepted_by = {PH}', (uid,))
    _safe_exec(f'DELETE FROM tasks WHERE posted_by = {PH}', (uid,))

    # Delete user row last (outside _safe_exec so any unexpected constraint surfaces in logs)
    cursor.execute(f'DELETE FROM users WHERE id = {PH}', (uid,))


@app.route('/api/admin/users/<user_id>', methods=['DELETE'])
@require_admin
def admin_delete_user(user_id):
    """Admin permanently deletes a user and all their data"""
    try:
        if user_id == '1':
            return jsonify({'success': False, 'message': 'Cannot delete admin user'}), 400

        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT id, name, email FROM users WHERE id = {PH}', (user_id,))
            user = cursor.fetchone()
            if not user:
                return jsonify({'success': False, 'message': 'User not found'}), 404
            user = dict_from_row(user) if not isinstance(user, dict) else user

            _purge_user_records(cursor, user_id)

            log_admin_action(cursor, request.user_id, 'delete_user', 'user', user_id,
                           f'Deleted user: {user.get("name")} ({user.get("email")})', request.remote_addr)

        return jsonify({'success': True, 'message': f'User {user_id} permanently deleted'}), 200
    except Exception as e:
        import traceback
        traceback.print_exc()
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/admin/users/<user_id>/adjust-balance', methods=['POST'])
@require_admin
def admin_adjust_balance(user_id):
    """Admin adjusts a user's wallet balance (add or deduct)"""
    try:
        data = request.get_json() or {}
        amount = float(data.get('amount', 0))
        reason = data.get('reason', '').strip()

        if amount == 0 or not reason:
            return jsonify({'success': False, 'message': 'Non-zero amount and reason are required'}), 400
        if abs(amount) > 50000:
            return jsonify({'success': False, 'message': 'Amount cannot exceed ±₹50,000'}), 400

        now = datetime.datetime.now(datetime.timezone.utc).isoformat()

        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT id, name FROM users WHERE id = {PH}', (user_id,))
            user = cursor.fetchone()
            if not user:
                return jsonify({'success': False, 'message': 'User not found'}), 404

            cursor.execute(f'UPDATE wallets SET balance = balance + {PH}, updated_at = {PH} WHERE user_id = {PH}', (amount, now, user_id))
            if cursor.rowcount == 0:
                return jsonify({'success': False, 'message': 'User wallet not found'}), 404

            cursor.execute(f'SELECT balance FROM wallets WHERE user_id = {PH}', (user_id,))
            new_balance = float(cursor.fetchone()[0])

            txn_type = 'admin_credit' if amount > 0 else 'admin_debit'
            cursor.execute(f'''
                INSERT INTO wallet_transactions (user_id, wallet_id, type, amount, balance_after, description, status, created_at)
                SELECT {PH}, w.id, {PH}, {PH}, {PH}, {PH}, 'completed', {PH}
                FROM wallets w WHERE w.user_id = {PH}
            ''', (user_id, txn_type, abs(amount), new_balance, f'Admin: {reason}', now, user_id))

            log_admin_action(cursor, request.user_id, 'adjust_balance', 'wallet', user_id,
                           f'{"+" if amount > 0 else ""}{amount}. Reason: {reason}. New balance: {new_balance}', request.remote_addr)

        return jsonify({'success': True, 'message': f'Balance adjusted by ₹{amount}', 'new_balance': new_balance}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


# ========================================
# STATIC FILE SERVING (Must come AFTER all API routes)
# ========================================


# ========================================
# ACCOUNT DELETION (GDPR)
# ========================================

@app.route('/api/user/delete-account', methods=['POST'])
@require_auth
def delete_account():
    """Delete user account and all associated data (GDPR right to be forgotten)"""
    data = request.get_json() or {}
    password = data.get('password', '')

    try:
        with get_db() as (cursor, conn):
            # Fetch user: need password_hash, auth_provider, email, google_id
            cursor.execute(
                f'SELECT password_hash, auth_provider, email, google_id FROM users WHERE id = {PH}',
                (request.user_id,)
            )
            user = cursor.fetchone()
            if not user:
                return jsonify({'success': False, 'message': 'User not found'}), 404
            user = dict_from_row(user)

            auth_provider = (user.get('auth_provider') or 'email').strip().lower()
            user_email = user.get('email')
            google_id = user.get('google_id')
            google_cred = (data.get('googleCredential') or data.get('credential') or '').strip()
            confirm_text = (data.get('confirmText') or '').strip().upper()
            has_usable_password = bool(user.get('password_hash'))

            # Google Sign-In users (or accounts verified via fresh Google credential / no password)
            # do not need a password to delete their account.
            google_verified_now = False
            if google_cred:
                try:
                    g_info = verify_google_id_token(google_cred)
                    if g_info and (g_info.get('email', '').lower() == (user_email or '').lower() or (google_id and g_info.get('sub') == google_id)):
                        google_verified_now = True
                except Exception:
                    pass

            skip_password = (
                auth_provider == 'google'
                or google_verified_now
                or (bool(google_id) and confirm_text == 'DELETE' and not password)
                or not has_usable_password
            )
            if not skip_password:
                if not password:
                    return jsonify({'success': False, 'message': 'Password or Google verification is required to confirm deletion'}), 400
                from werkzeug.security import check_password_hash
                if not check_password_hash(user['password_hash'], password):
                    return jsonify({'success': False, 'message': 'Incorrect password'}), 401

            # Check for active tasks
            cursor.execute(
                f"SELECT COUNT(*) as cnt FROM tasks WHERE (posted_by = {PH} OR accepted_by = {PH}) AND status IN ('active', 'accepted')",
                (request.user_id, request.user_id)
            )
            active = dict_from_row(cursor.fetchone())
            if active and active['cnt'] > 0:
                return jsonify({'success': False, 'message': 'Cannot delete account with active tasks. Complete or cancel them first.'}), 400

            # Check for pending withdrawals
            cursor.execute(
                f"SELECT COUNT(*) as cnt FROM withdrawal_requests WHERE user_id = {PH} AND status = 'pending'",
                (request.user_id,)
            )
            pending = dict_from_row(cursor.fetchone())
            if pending and pending['cnt'] > 0:
                return jsonify({'success': False, 'message': 'Cannot delete account with pending withdrawals.'}), 400

            uid = request.user_id
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()

            # Record self-deletion — does NOT block re-registration.
            # Only admin-deleted entries (deleted_by='admin') block sign-up.
            if user_email:
                try:
                    cursor.execute('SAVEPOINT sp_del_rec')
                    cursor.execute("ALTER TABLE deleted_accounts ADD COLUMN IF NOT EXISTS deleted_by VARCHAR(20) DEFAULT 'self'")
                    cursor.execute(
                        f"INSERT INTO deleted_accounts (email, google_id, deleted_at, deleted_by) VALUES ({PH}, {PH}, {PH}, 'self') ON CONFLICT (email) DO UPDATE SET deleted_at = EXCLUDED.deleted_at, deleted_by = 'self'",
                        (user_email, google_id, now)
                    )
                    cursor.execute('RELEASE SAVEPOINT sp_del_rec')
                except Exception as _de:
                    print(f'[DELETE ACCOUNT] deleted_accounts log skipped: {_de}')
                    try:
                        cursor.execute('ROLLBACK TO SAVEPOINT sp_del_rec')
                    except Exception:
                        pass

            _purge_user_records(cursor, uid)

            conn.commit()

            print(f"🗑️ Account deleted: user {uid} ({user_email})")

        return jsonify({'success': True, 'message': 'Account deleted successfully'}), 200

    except Exception as e:
        import traceback
        traceback.print_exc()
        print(f"❌ Error deleting account: {e}")
        return jsonify({'success': False, 'message': 'Failed to delete account'}), 500


# ========================================
# TASK NOTIFICATION BROADCAST ENDPOINTS
# ========================================

import threading
_notified_task_events = set()  # set of (int(task_id), str(user_id), notif_type)
_notified_events_lock = threading.Lock()

def _offer_radius_km_for_category(category):
    """Return offer broadcast radius in km: 30km for Delivery/Transport/Moving, 10km otherwise."""
    cat = str(category or '').lower().strip()
    if cat in ('delivery', 'moving', 'transport', 'pickup'):
        return 30.0
    return 10.0


def _extract_time_slot(description):
    import re as _re_ts
    if not description:
        return ''
    m = _re_ts.search(r'(?:•\s*)?Time Slot:\s*([^\n]+)', str(description), _re_ts.IGNORECASE)
    return m.group(1).strip() if m else ''


def _notify_task_updated_async(task_id, new_price, old_price):
    """Send background task_updated FCM pushes to accepted helper & matched nearby candidates."""
    import threading as _tu_thread

    def _run():
        try:
            with get_db() as (_c, _):
                _c.execute(
                    f'SELECT id, posted_by, accepted_by, title, category, price, location_lat, location_lng '
                    f'FROM tasks WHERE id = {PH}', (task_id,))
                row = _c.fetchone()
                t = dict_from_row(row) if row else None
            if not t:
                return
            t_title = t.get('title') or 'Task'
            cat_disp = t.get('category') or ''
            radius_km = _offer_radius_km_for_category(cat_disp)
            t_lat = t.get('location_lat')
            t_lng = t.get('location_lng')
            poster_id = t.get('posted_by')
            accepted_id = t.get('accepted_by')

            target_uids = set()
            if accepted_id and str(accepted_id) != str(poster_id):
                target_uids.add(str(accepted_id))

            with get_db() as (_c, _):
                _c.execute(f'''
                    SELECT DISTINCT user_id FROM notifications
                    WHERE task_id = {PH} AND notification_type IN ('skill_matched', 'nearby_task')
                      AND user_id != {PH}
                ''', (task_id, poster_id))
                for r in _c.fetchall():
                    target_uids.add(str(r[0]))

                if t_lat is not None and t_lng is not None and len(target_uids) < 25:
                    _c.execute(f'''
                        SELECT id, last_lat, last_lng FROM users
                        WHERE fcm_token IS NOT NULL
                          AND kyc_status IN ('approved', 'verified')
                          AND id != {PH}
                          AND last_lat IS NOT NULL AND last_lng IS NOT NULL
                    ''', (poster_id,))
                    for u in _c.fetchall():
                        ud = dict_from_row(u)
                        try:
                            if _haversine_km(float(t_lat), float(t_lng), float(ud['last_lat']), float(ud['last_lng'])) <= radius_km:
                                target_uids.add(str(ud['id']))
                        except Exception:
                            pass

            if float(new_price or 0) > float(old_price or 0):
                n_title = 'Task Offer Increased! 📈'
                n_body = f'"{t_title}" offer increased to ₹{int(float(new_price))}'
            else:
                n_title = 'Task Updated 🔔'
                n_body = f'"{t_title}" details/offer updated (₹{int(float(new_price))})'

            for uid in target_uids:
                try:
                    send_fcm_to_user(
                        uid,
                        n_title,
                        n_body,
                        data={
                            'type': 'task_updated',
                            'task_id': str(task_id),
                            'title': str(t_title),
                            'category': str(cat_disp),
                            'price': str(new_price),
                        },
                        channel='workmate4u_main',
                    )
                except Exception:
                    pass
        except Exception as err:
            print(f'[FCM] task_updated async error: {err}')

    _tu_thread.Thread(target=_run, daemon=True).start()


def _do_notify_skill_matched(task_id, poster_user_id):
    """Send FCM + Socket.IO skill_matched notifications for task_id to verified helpers
    whose skills match and who are within radius (10km general/repair/home/grocery, 30km delivery)."""
    import json as _nsj, datetime as _nsdt

    def _norm(v):
        return ' '.join(str(v or '').lower()
            .replace('_', ' ').replace('&', ' and ').replace('/', ' ').split())

    _aliases = {
        'delivery':       {'delivery', 'deliver', 'transport'},
        'transport':      {'transport', 'delivery', 'deliver', 'driving'},
        'pickup':         {'pickup', 'delivery', 'deliver'},
        'moving':         {'moving', 'moving packing', 'moving and packing', 'packing'},
        'groceries':      {'groceries', 'grocery', 'shopping', 'errands'},
        'cooking':        {'cooking', 'cook'},
        'cleaning':       {'cleaning', 'clean'},
        'laundry':        {'laundry'},
        'household':      {'household', 'errands'},
        'shopping':       {'shopping', 'errands'},
        'electrician':    {'electrician', 'electrical'},
        'plumbing':       {'plumbing', 'plumber'},
        'carpentry':      {'carpentry', 'carpenter'},
        'painting':       {'painting', 'painter'},
        'repair':         {'repair', 'tech support'},
        'vehicle':        {'vehicle', 'driving'},
        'freelancer':     {'freelancer', 'graphic design', 'graphic design and branding',
                           'video editing', 'video and audio editing',
                           'web development', 'web, app and tech projects', 'web app tech',
                           'digital marketing', 'business, office and admin', 'business admin',
                           'translation', 'data entry'},
        'graphic_design': {'graphic design', 'graphic design and branding', 'branding',
                           'logo design', 'freelancer'},
        'web_app_tech':   {'web, app and tech projects', 'web app tech', 'web development',
                           'app development', 'tech projects', 'freelancer'},
        'video_audio_editing': {'video and audio editing', 'video editing', 'audio editing',
                                'reel editing', 'freelancer'},
        'digital_marketing': {'digital marketing', 'seo', 'social media marketing',
                              'google ads', 'freelancer'},
        'business_admin': {'business, office and admin', 'business admin', 'office admin',
                           'virtual assistant', 'excel', 'data entry', 'freelancer'},
        'data_entry':     {'data entry'},
        'photography':    {'photography'},
        'gardening':      {'gardening'},
        'beauty':         {'beauty'},
        'pet_care':       {'pet care'},
        'child_care':     {'child care', 'babysitting'},
        'elder_care':     {'elder care'},
        'errands':        {'errands', 'shopping'},
        'queue_standing': {'errands'},
        'event_help':     {'event help'},
        'tech_support':   {'tech support', 'technical support', 'electrical'},
        'assembly':       {'assembly'},
        'security':       {'security'},
    }

    def _terms(v):
        n = _norm(v)
        if not n:
            return set()
        t = {n}
        if n in _aliases:
            t.update(_aliases[n])
        for key, vals in _aliases.items():
            if n in vals:
                t.add(key)
                t.update(vals)
        return {_norm(x) for x in t if _norm(x)}

    try:
        with get_db() as (cursor, _):
            cursor.execute(
                f'SELECT id, posted_by, title, category, description, price, '
                f'location_lat, location_lng, location_address '
                f'FROM tasks WHERE id = {PH}', (task_id,))
            row = cursor.fetchone()
            task = dict_from_row(row) if row else None
        if not task:
            print(f'[FCM] notify-skills: task {task_id} not found')
            return 0

        cat       = (task.get('category') or '').lower()
        cat_disp  = task.get('category', 'General')
        price     = task.get('price', 0)
        title_raw = task.get('title', '')
        desc_raw  = task.get('description') or ''
        t_lat     = task.get('location_lat')
        t_lng     = task.get('location_lng')
        t_addr    = task.get('location_address') or ''
        radius_km = _offer_radius_km_for_category(cat)
        time_slot = _extract_time_slot(desc_raw)
        search_text = ' '.join(filter(None, [
            _norm(cat), _norm(title_raw),
            _norm(desc_raw),
            _norm(cat_disp),
            ' '.join(sorted(_terms(cat))),
        ]))

        _ensure_bio_skills_columns()
        _ensure_user_location_columns()
        _ensure_fcm_token_column()
        with get_db() as (cursor, _):
            cursor.execute(f'''
                SELECT id, fcm_token, skills, kyc_status, last_lat, last_lng,
                       is_delivery_partner, vehicle_verification_status
                FROM users
                WHERE id != {PH}
                  AND (
                    (kyc_status IN ('approved', 'verified')
                     AND skills IS NOT NULL
                     AND skills NOT IN ({PH}, {PH}, {PH}))
                    OR (is_delivery_partner = 1
                        AND LOWER(COALESCE(vehicle_verification_status, '')) = 'verified')
                  )
            ''', (poster_user_id, '[]', '', 'null'))
            candidates = [dict_from_row(r) for r in cursor.fetchall()]

        # Pre-fetch users who already received a skill_matched notification for this task
        try:
            with get_db() as (_dc, _):
                _dc.execute(f'''
                    SELECT DISTINCT user_id FROM notifications
                    WHERE task_id = {PH} AND notification_type = 'skill_matched'
                ''', (task_id,))
                _already_skill_notified = {str(r[0]) for r in _dc.fetchall()}
        except Exception:
            _already_skill_notified = set()

        print(f'[FCM] notify-skills task={task_id} cat={cat!r} radius={radius_km}km '
              f'search={search_text[:80]!r} candidates={len(candidates)}')

        notified = 0
        matched_user_ids = []
        for user in candidates:
            try:
                u_id_str = str(user['id'])
                if u_id_str in _already_skill_notified:
                    continue

                raw = user.get('skills', '[]')
                try:
                    parsed_skills = _nsj.loads(raw) if isinstance(raw, str) else (raw or [])
                except Exception:
                    parsed_skills = []
                user_skills = [str(s).lower() for s in (parsed_skills or [])]
                matched = any(
                    any(t and t in search_text for t in _terms(sk))
                    for sk in user_skills
                )
                if not matched:
                    is_deliv_cat = (
                        cat in ('delivery', 'moving', 'transport', 'pickup')
                        or 'delivery' in cat
                        or 'transport' in cat
                        or 'moving' in cat
                    )
                    is_deliv_partner = (
                        bool(user.get('is_delivery_partner'))
                        and str(user.get('vehicle_verification_status') or '').lower() == 'verified'
                    )
                    if not (is_deliv_cat and is_deliv_partner):
                        continue

                dist_km = None
                if t_lat is not None and t_lng is not None:
                    u_lat = user.get('last_lat')
                    u_lng = user.get('last_lng')
                    if u_lat is None or u_lng is None:
                        continue
                    dist_km = _haversine_km(float(t_lat), float(t_lng), float(u_lat), float(u_lng))
                    if dist_km > radius_km:
                        continue

                # Thread-safe in-memory deduplication across concurrent threads/requests
                evt_key = (int(task_id), u_id_str, 'skill_matched')
                with _notified_events_lock:
                    if evt_key in _notified_task_events:
                        continue
                    _notified_task_events.add(evt_key)
                    if len(_notified_task_events) > 20000:
                        _notified_task_events.clear()

                _already_skill_notified.add(u_id_str)
                matched_user_ids.append(u_id_str)
                n_title = '\U0001f4bc Task Matching Your Skills!'
                n_body  = f'"{title_raw}" \u2014 \u20b9{price} \u2014 {cat_disp}'
                _now = _nsdt.datetime.now(_nsdt.timezone.utc).isoformat()
                try:
                    with get_db() as (_nc, _nconn):
                        _nc.execute(f'''
                            INSERT INTO notifications
                                (user_id, task_id, notification_type, title,
                                 message, status, data, created_at)
                            VALUES ({PH},{PH},{PH},{PH},{PH},{PH},{PH},{PH})
                        ''', (user['id'], task_id, 'skill_matched', n_title, n_body,
                              'unread',
                              _nsj.dumps({'type': 'skill_matched', 'taskId': str(task_id),
                                          'label': '\U0001f441\ufe0f View Task'}),
                              _now))
                        _nconn.commit()
                except Exception:
                    pass
                send_fcm_to_user(
                    user['id'],
                    n_title,
                    n_body,
                    data={
                        'type': 'skill_matched',
                        'task_id': str(task_id),
                        'title': str(title_raw),
                        'category': str(cat_disp),
                        'description': str(desc_raw),
                        'price': str(price),
                        'address': str(t_addr),
                        'lat': '' if t_lat is None else str(t_lat),
                        'lng': '' if t_lng is None else str(t_lng),
                        'time_slot': str(time_slot),
                        'radius_km': str(radius_km),
                        'posted_by': str(poster_user_id),
                        'distance_km': '' if dist_km is None else f'{dist_km:.1f}',
                    },
                    channel='workmate4u_matched',
                    app_type='partner',
                )
                notified += 1
            except Exception:
                pass

        if matched_user_ids:
            try:
                socketio.emit('new_task_offer', {
                    'task_id': str(task_id),
                    'posted_by': str(poster_user_id),
                    'title': str(title_raw),
                    'category': str(cat_disp),
                    'description': str(desc_raw),
                    'price': float(price or 0),
                    'address': str(t_addr),
                    'lat': float(t_lat) if t_lat is not None else None,
                    'lng': float(t_lng) if t_lng is not None else None,
                    'time_slot': time_slot,
                    'radius_km': radius_km,
                    'target_user_ids': matched_user_ids,
                    'require_verified_skill': True,
                })
            except Exception:
                pass
        print(f'[FCM] notify-skills task={task_id}: notified {notified} user(s)')
        return notified
    except Exception as e:
        print(f'[FCM] notify-skills error: {e}')
        return 0


def _do_notify_nearby(task_id, poster_user_id):
    """Send FCM nearby_task notifications for task_id to verified helpers within
    radius (10km general/repair/home/grocery, 30km delivery).
    Skips users who already received a skill_matched or nearby_task push for the same task."""
    import json as _nj, datetime as _dt
    try:
        with get_db() as (cursor, _):
            cursor.execute(
                f'SELECT id, posted_by, title, category, description, price, '
                f'location_lat, location_lng, location_address FROM tasks WHERE id = {PH}', (task_id,))
            row = cursor.fetchone()
            task = dict_from_row(row) if row else None
        if not task:
            print(f'[FCM] notify-nearby: task {task_id} not found')
            return 0

        t_lat = task.get('location_lat')
        t_lng = task.get('location_lng')
        if t_lat is None or t_lng is None:
            print(f'[FCM] notify-nearby task={task_id}: no location, skipping')
            return 0
        t_lat, t_lng = float(t_lat), float(t_lng)

        title_raw = task.get('title', '')
        cat_disp  = task.get('category', 'General')
        desc_raw  = task.get('description') or ''
        t_addr    = task.get('location_address') or ''
        price     = task.get('price', 0)
        radius_km = _offer_radius_km_for_category(cat_disp)
        time_slot = _extract_time_slot(desc_raw)

        _ensure_user_location_columns()
        _ensure_fcm_token_column()
        with get_db() as (cursor, _):
            cursor.execute(f'''
                SELECT id, fcm_token, last_lat, last_lng FROM users
                WHERE id != {PH}
                  AND (
                    kyc_status IN ('approved', 'verified')
                    OR (is_delivery_partner = 1
                        AND LOWER(COALESCE(vehicle_verification_status, '')) = 'verified')
                  )
                  AND last_lat IS NOT NULL
                  AND last_lng IS NOT NULL
            ''', (poster_user_id,))
            candidates = [dict_from_row(r) for r in cursor.fetchall()]

        try:
            with get_db() as (_dc, _):
                _dc.execute(f'''
                    SELECT DISTINCT user_id FROM notifications
                    WHERE task_id = {PH} AND notification_type IN ('skill_matched', 'nearby_task')
                ''', (task_id,))
                _already = {str(r[0]) for r in _dc.fetchall()}
        except Exception:
            _already = set()

        notified = 0
        nearby_uids = []
        for user in candidates:
            try:
                u_id_str = str(user['id'])
                if u_id_str in _already:
                    continue

                u_lat = user.get('last_lat')
                u_lng = user.get('last_lng')
                if u_lat is None or u_lng is None:
                    continue
                dist_km = _haversine_km(t_lat, t_lng, float(u_lat), float(u_lng))
                if dist_km > radius_km:
                    continue

                # Thread-safe in-memory deduplication across concurrent threads/requests
                evt_key = (int(task_id), u_id_str, 'nearby_task')
                with _notified_events_lock:
                    if evt_key in _notified_task_events:
                        continue
                    _notified_task_events.add(evt_key)
                    if len(_notified_task_events) > 20000:
                        _notified_task_events.clear()

                _already.add(u_id_str)
                nearby_uids.append(u_id_str)
                n_title = '\U0001f4cd New Task Near You!'
                n_body  = f'"{title_raw}" \u2014 \u20b9{price} \u2014 {cat_disp}'
                _now = _dt.datetime.now(_dt.timezone.utc).isoformat()
                try:
                    with get_db() as (_nc, _nconn):
                        _nc.execute(f'''
                            INSERT INTO notifications
                                (user_id, task_id, notification_type, title,
                                 message, status, data, created_at)
                            VALUES ({PH},{PH},{PH},{PH},{PH},{PH},{PH},{PH})
                        ''', (user['id'], task_id, 'nearby_task', n_title, n_body,
                              'unread',
                              _nj.dumps({'type': 'nearby_task', 'taskId': task_id,
                                         'label': '\U0001f441\ufe0f View Task'}),
                              _now))
                        _nconn.commit()
                except Exception:
                    pass
                send_fcm_to_user(
                    user['id'],
                    n_title,
                    n_body,
                    data={
                        'type': 'nearby_task',
                        'task_id': str(task_id),
                        'title': str(title_raw),
                        'category': str(cat_disp),
                        'description': str(desc_raw),
                        'price': str(price),
                        'address': str(t_addr),
                        'lat': str(t_lat),
                        'lng': str(t_lng),
                        'time_slot': str(time_slot),
                        'radius_km': str(radius_km),
                        'posted_by': str(poster_user_id),
                        'distance_km': f'{dist_km:.1f}',
                    },
                    channel='workmate4u_matched',
                    app_type='partner',
                )
                notified += 1
            except Exception:
                pass
        _OFFER_CATS = {
            'delivery', 'moving', 'transport', 'pickup',
            'delivery & transport', 'delivery and transport', 'moving & packing',
            'electrician', 'plumbing', 'carpentry', 'vehicle', 'painting', 'repair',
            'cleaning', 'cooking', 'laundry', 'gardening', 'beauty', 'home',
            'household', 'pet_care', 'child_care', 'elder_care',
            'groceries', 'grocery', 'shopping',
            'freelancer', 'graphic_design', 'web_app_tech',
            'video_audio_editing', 'photography', 'drawing', 'event_help',
        }
        if nearby_uids and str(cat_disp or '').lower().strip() in _OFFER_CATS:
            try:
                socketio.emit('new_task_offer', {
                    'task_id': str(task_id),
                    'posted_by': str(poster_user_id),
                    'title': str(title_raw),
                    'category': str(cat_disp),
                    'description': str(desc_raw),
                    'price': float(price or 0),
                    'address': str(t_addr),
                    'lat': float(t_lat),
                    'lng': float(t_lng),
                    'time_slot': time_slot,
                    'radius_km': radius_km,
                    'target_user_ids': nearby_uids,
                    'require_verified_skill': False,
                })
            except Exception:
                pass
        print(f'[FCM] notify-nearby task={task_id}: notified {notified} user(s)')
        return notified
    except Exception as e:
        print(f'[FCM] notify-nearby error: {e}')
        return 0


@app.route('/api/tasks/<int:task_id>/notify-skills', methods=['POST'])
@require_auth
def notify_task_skills(task_id):
    """Push FCM notification (type: skill_matched) to every user whose profile
    skills overlap with this task's category/title/description.
    Delegates to _do_notify_skill_matched with thread-safe deduplication.
    Only the task poster may call this endpoint."""
    try:
        with get_db() as (cursor, _):
            cursor.execute(f'SELECT posted_by FROM tasks WHERE id = {PH}', (task_id,))
            row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Task not found'}), 404
        poster_id = str(row[0] if isinstance(row, (list, tuple)) else row.get('posted_by', ''))
        if str(request.user_id) != poster_id:
            return jsonify({'success': False, 'message': 'Not authorised'}), 403

        notified = _do_notify_skill_matched(task_id, poster_id)
        return jsonify({'success': True, 'notified': notified})
    except Exception as e:
        print(f'[FCM] notify-skills error: {e}')
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/tasks/<int:task_id>/notify-nearby', methods=['POST'])
@require_auth
def notify_task_nearby(task_id):
    """Push FCM notification (type: nearby_task) to every user within 2 km of
    the task's location, regardless of their skills or the task's category.
    Delegates to _do_notify_nearby with thread-safe deduplication and 2 km radius.
    Only the task poster may call this endpoint."""
    try:
        with get_db() as (cursor, _):
            cursor.execute(
                f'SELECT posted_by, location_lat, location_lng FROM tasks WHERE id = {PH}',
                (task_id,)
            )
            row = cursor.fetchone()
        if not row:
            return jsonify({'success': False, 'message': 'Task not found'}), 404
        poster_id = str(row[0] if isinstance(row, (list, tuple)) else row.get('posted_by', ''))
        if str(request.user_id) != poster_id:
            return jsonify({'success': False, 'message': 'Not authorised'}), 403

        notified = _do_notify_nearby(task_id, poster_id)
        return jsonify({'success': True, 'notified': notified})
    except Exception as e:
        print(f'[FCM] notify-nearby error: {e}')
        return jsonify({'success': False, 'message': str(e)}), 500


# ========================================
# DISPUTE RESOLUTION SYSTEM
# ========================================

@app.route('/api/tasks/<int:task_id>/dispute', methods=['POST'])
@require_auth
def file_dispute(task_id):
    """File a dispute for a task"""
    data = request.get_json()
    reason = data.get('reason', '').strip()
    details = data.get('details', '').strip()
    
    if not reason:
        return jsonify({'success': False, 'message': 'Dispute reason is required'}), 400
    
    if len(reason) > 200:
        return jsonify({'success': False, 'message': 'Reason must be under 200 characters'}), 400
    
    try:
        with get_db() as (cursor, conn):
            # Verify task exists and user is involved
            cursor.execute(f'SELECT id, posted_by, accepted_by, status FROM tasks WHERE id = {PH}', (task_id,))
            task = dict_from_row(cursor.fetchone())
            if not task:
                return jsonify({'success': False, 'message': 'Task not found'}), 404
            
            if request.user_id not in [str(task.get('posted_by', '')), str(task.get('accepted_by', ''))]:
                return jsonify({'success': False, 'message': 'You are not involved in this task'}), 403
            
            # Check for existing open dispute
            cursor.execute(f"SELECT id FROM disputes WHERE task_id = {PH} AND status IN ('open', 'under_review')", (task_id,))
            if cursor.fetchone():
                return jsonify({'success': False, 'message': 'A dispute is already open for this task'}), 400
            
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(f'''
                INSERT INTO disputes (task_id, filed_by, reason, details, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (task_id, request.user_id, html_escape(reason), html_escape(details), 'open', now))
            
            # Notify admin
            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', ('1', task_id, 'dispute', 'New Dispute Filed',
                  f'Dispute filed by user {request.user_id} for task #{task_id}: {reason}',
                  'unread', now))
            
            conn.commit()
        
        return jsonify({'success': True, 'message': 'Dispute filed successfully. Our team will review it.'}), 201
        
    except Exception as e:
        print(f"❌ Error filing dispute: {e}")
        return jsonify({'success': False, 'message': 'Failed to file dispute'}), 500


@app.route('/api/user/disputes', methods=['GET'])
@require_auth
def get_user_disputes():
    """Get disputes for current user"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT d.*, t.title as task_title
                FROM disputes d
                JOIN tasks t ON d.task_id = t.id
                WHERE d.filed_by = {PH}
                ORDER BY d.created_at DESC
            ''', (request.user_id,))
            disputes = [dict_from_row(row) for row in cursor.fetchall()]
        
        return jsonify({'success': True, 'disputes': disputes}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to load disputes'}), 500


@app.route('/api/admin/disputes', methods=['GET'])
@require_admin
def admin_get_disputes():
    """Admin: get all disputes"""
    
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT d.*, t.title as task_title, u.name as filed_by_name
                FROM disputes d
                JOIN tasks t ON d.task_id = t.id
                JOIN users u ON d.filed_by = u.id
                ORDER BY d.created_at DESC
                LIMIT 50
            ''')
            disputes = [dict_from_row(row) for row in cursor.fetchall()]
        
        return jsonify({'success': True, 'disputes': disputes}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to load disputes'}), 500


@app.route('/api/admin/disputes/<int:dispute_id>/resolve', methods=['POST'])
@require_admin
def admin_resolve_dispute(dispute_id):
    """Admin: resolve a dispute"""
    
    data = request.get_json()
    decision = data.get('decision', '').strip()
    refund_amount = float(data.get('refundAmount', 0))
    
    if not decision:
        return jsonify({'success': False, 'message': 'Decision is required'}), 400
    
    try:
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT * FROM disputes WHERE id = {PH}', (dispute_id,))
            dispute = dict_from_row(cursor.fetchone())
            if not dispute:
                return jsonify({'success': False, 'message': 'Dispute not found'}), 404
            
            cursor.execute(f'''
                UPDATE disputes SET status = 'resolved', resolution = {PH}, resolved_by = {PH}, resolved_at = {PH}
                WHERE id = {PH}
            ''', (html_escape(decision), request.user_id, now, dispute_id))
            
            # Process refund if applicable
            if refund_amount > 0:
                filed_by = dispute['filed_by']
                wallet = get_or_create_wallet(filed_by)
                new_balance = float(wallet['balance']) + refund_amount
                
                cursor.execute(f'''
                    UPDATE wallets SET balance = {PH}, total_earned = total_earned + {PH} WHERE id = {PH}
                ''', (new_balance, refund_amount, wallet['id']))
                
                cursor.execute(f'''
                    INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, task_id, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', (wallet['id'], filed_by, 'credit', refund_amount, new_balance,
                      f'Dispute resolution refund', dispute['task_id'], now))
            
            # Notify the filer
            cursor.execute(f'''
                INSERT INTO notifications (user_id, task_id, notification_type, title, message, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (dispute['filed_by'], dispute['task_id'], 'dispute_resolved',
                  'Dispute Resolved',
                  f'Your dispute has been resolved: {decision}' + (f' Refund: ₹{refund_amount:.2f}' if refund_amount > 0 else ''),
                  'unread', now))
            
            conn.commit()
        
        return jsonify({'success': True, 'message': 'Dispute resolved'}), 200
    except Exception as e:
        print(f"❌ Error resolving dispute: {e}")
        return jsonify({'success': False, 'message': 'Failed to resolve dispute'}), 500


# ========================================
# BOOKMARKS
# ========================================

@app.route('/api/tasks/<int:task_id>/bookmark', methods=['POST'])
@require_auth
def toggle_bookmark(task_id):
    """Toggle bookmark on a task"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT id FROM bookmarks WHERE user_id = {PH} AND task_id = {PH}', 
                          (request.user_id, task_id))
            existing = cursor.fetchone()
            
            if existing:
                cursor.execute(f'DELETE FROM bookmarks WHERE user_id = {PH} AND task_id = {PH}', 
                              (request.user_id, task_id))
                conn.commit()
                return jsonify({'success': True, 'bookmarked': False, 'message': 'Bookmark removed'}), 200
            else:
                now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                cursor.execute(f'''
                    INSERT INTO bookmarks (user_id, task_id, created_at) VALUES ({PH}, {PH}, {PH})
                ''', (request.user_id, task_id, now))
                conn.commit()
                return jsonify({'success': True, 'bookmarked': True, 'message': 'Task bookmarked'}), 201
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to update bookmark'}), 500


@app.route('/api/user/bookmarks', methods=['GET'])
@require_auth
def get_bookmarks():
    """Get user's bookmarked tasks"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT t.*, u.name as poster_name, u.rating as poster_rating
                FROM bookmarks b
                JOIN tasks t ON b.task_id = t.id
                LEFT JOIN users u ON t.posted_by = u.id
                WHERE b.user_id = {PH}
                ORDER BY b.created_at DESC
            ''', (request.user_id,))
            tasks = [dict_from_row(row) for row in cursor.fetchall()]
        
        return jsonify({'success': True, 'tasks': tasks}), 200
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to load bookmarks'}), 500


# ========================================
# TRANSACTION EXPORT
# ========================================

@app.route('/api/wallet/export', methods=['GET'])
@require_auth
def export_transactions():
    """Export wallet transactions as CSV"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT type, amount, balance_after, description, created_at
                FROM wallet_transactions
                WHERE user_id = {PH}
                ORDER BY created_at DESC
            ''', (request.user_id,))
            rows = [dict_from_row(row) for row in cursor.fetchall()]
        
        import io, csv
        output = io.StringIO()
        writer = csv.writer(output)
        writer.writerow(['Date', 'Type', 'Amount (₹)', 'Balance After (₹)', 'Description'])
        for r in rows:
            writer.writerow([
                r.get('created_at', ''),
                r.get('type', ''),
                r.get('amount', 0),
                r.get('balance_after', 0),
                r.get('description', '')
            ])
        
        from flask import Response
        csv_data = output.getvalue()
        return Response(
            csv_data,
            mimetype='text/csv',
            headers={'Content-Disposition': f'attachment; filename=transactions_{request.user_id}.csv'}
        )
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to export transactions'}), 500



# ========================================
# AI TASK MATCHING — RECOMMENDED FOR YOU
# ========================================

def _haversine_km(lat1, lon1, lat2, lon2):
    """Return distance in km between two lat/lng points."""
    import math
    R = 6371
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlam = math.radians(lon2 - lon1)
    a = math.sin(dphi/2)**2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlam/2)**2
    return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


@app.route('/api/tasks/recommended', methods=['GET'])
@require_auth
def get_recommended_tasks():
    """
    Return up to 10 tasks ranked by a smart scoring algorithm:
      - Category affinity  (50 pts for top category, 30 for second)
      - Distance           (closer = more points)
      - Price              (higher pay = bonus)
      - Freshness          (posted recently = bonus)
    Requires ?lat=&lng= query params (user's current location).
    """
    try:
        user_lat = request.args.get('lat', type=float)
        user_lng = request.args.get('lng', type=float)
        if user_lat is None or user_lng is None:
            return jsonify({'success': False, 'message': 'lat and lng are required'}), 400

        now = datetime.datetime.now(datetime.timezone.utc)

        with get_db() as (cursor, conn):
            # ── 1. Discover user's top 2 preferred categories from history ──
            cursor.execute(f"""
                SELECT category, COUNT(*) AS cnt
                FROM tasks
                WHERE accepted_by = {PH} AND status IN ('completed', 'active')
                GROUP BY category
                ORDER BY cnt DESC
                LIMIT 5
            """, (request.user_id,))
            rows = cursor.fetchall()
            cat_ranks = {}
            for i, r in enumerate(rows):
                cat_ranks[r['category']] = max(0, 50 - i * 10)  # 50, 40, 30, 20, 10 …

            # ── 2. Fetch all active tasks (exclude tasks posted by this user) ──
            cursor.execute(f"""
                SELECT id, title, description, category,
                       location_lat, location_lng, location_address,
                       price, service_charge, posted_by, posted_at, expires_at
                FROM tasks
                WHERE status = 'active'
                  AND expires_at > {PH}
                  AND posted_by != {PH}
                ORDER BY posted_at DESC
                LIMIT 200
            """, (now.isoformat(), request.user_id))
            tasks_raw = cursor.fetchall()

            # ── 3. Score each task ──
            scored = []
            for t in tasks_raw:
                score = 0

                # Category affinity
                score += cat_ranks.get(t['category'], 0)

                # Distance (penalise far tasks, reward nearby)
                if t['location_lat'] and t['location_lng']:
                    dist_km = _haversine_km(user_lat, user_lng,
                                            float(t['location_lat']),
                                            float(t['location_lng']))
                    if dist_km <= 1:
                        score += 40
                    elif dist_km <= 3:
                        score += 30
                    elif dist_km <= 5:
                        score += 20
                    elif dist_km <= 10:
                        score += 10
                    elif dist_km > 20:
                        score -= 20
                else:
                    dist_km = None

                # Price attractiveness (log scale, capped at 30 pts)
                import math
                score += min(30, int(math.log1p(float(t['price'])) * 4))

                # Freshness bonus
                try:
                    posted = datetime.datetime.fromisoformat(str(t['posted_at']).replace('Z', '+00:00'))
                    if posted.tzinfo is None:
                        posted = posted.replace(tzinfo=datetime.timezone.utc)
                    age_hours = (now - posted).total_seconds() / 3600
                    if age_hours < 1:
                        score += 20
                    elif age_hours < 3:
                        score += 10
                    elif age_hours < 6:
                        score += 5
                except Exception:
                    pass

                scored.append((score, dist_km, t))

            # ── 4. Sort by score desc, return top 10 ──
            scored.sort(key=lambda x: x[0], reverse=True)
            results = []
            for score, dist_km, t in scored[:10]:
                results.append({
                    'id': t['id'],
                    'title': t['title'],
                    'description': t['description'],
                    'category': t['category'],
                    'location': {
                        'lat': float(t['location_lat']) if t['location_lat'] else None,
                        'lng': float(t['location_lng']) if t['location_lng'] else None,
                        'address': t['location_address'],
                    },
                    'price': normalize_repair_visit_price(t['category'], t['price']),
                    'serviceCharge': float(t['service_charge'] or 0),
                    'postedAt': str(t['posted_at']),
                    'expiresAt': str(t['expires_at']),
                    'distanceKm': round(dist_km, 2) if dist_km is not None else None,
                    'matchScore': score,
                })

        return jsonify({'success': True, 'tasks': results})
    except Exception as e:
        import traceback; traceback.print_exc()
        return jsonify({'success': False, 'message': 'Could not fetch recommendations'}), 500


# ========================================
# TASK SEARCH BY KEYWORD (SERVER-SIDE)
# ========================================

@app.route('/api/tasks/search', methods=['GET'])
def search_tasks():
    """Search tasks by keyword with server-side filtering"""
    keyword = request.args.get('q', '').strip()
    category = request.args.get('category', '').strip()
    min_price = request.args.get('min_price', type=float) or request.args.get('min_budget', type=float)
    max_price = request.args.get('max_price', type=float) or request.args.get('max_budget', type=float)
    page = request.args.get('page', 1, type=int)
    limit = request.args.get('limit', 20, type=int)
    limit = min(max(limit, 1), 100)

    now = datetime.datetime.now(datetime.timezone.utc).isoformat()

    try:
        with get_db() as (cursor, conn):
            conditions = [f"status = 'active'", f"expires_at > {PH}"]
            params = [now]

            if keyword:
                conditions.append(f"(LOWER(title) LIKE {PH} OR LOWER(description) LIKE {PH} OR LOWER(category) LIKE {PH})")
                kw = f"%{keyword.lower()}%"
                params.extend([kw, kw, kw])

            if category and category != 'all':
                conditions.append(f"category = {PH}")
                params.append(category)

            if min_price is not None:
                conditions.append(f"price >= {PH}")
                params.append(min_price)

            if max_price is not None:
                conditions.append(f"price <= {PH}")
                params.append(max_price)

            where = " AND ".join(conditions)

            # Count total
            cursor.execute(f'SELECT COUNT(*) as total FROM tasks WHERE {where}', tuple(params))
            total = dict_from_row(cursor.fetchone())['total']

            # Paginated results
            offset = (page - 1) * limit
            cursor.execute(f'''
                SELECT id, title, description, category, location_lat, location_lng,
                       location_address, price, service_charge, posted_by, posted_at, expires_at, status
                FROM tasks WHERE {where}
                ORDER BY posted_at DESC
                LIMIT {PH} OFFSET {PH}
            ''', tuple(params) + (limit, offset))

            rows = cursor.fetchall()
            task_list = []
            for task in rows:
                task = dict_from_row(task)
                poster_name = 'Anonymous'
                poster_rating = 5.0
                try:
                    if task.get('posted_by'):
                        cursor.execute(f'SELECT name, rating FROM users WHERE id = {PH}', (task['posted_by'],))
                        u = cursor.fetchone()
                        if u:
                            u = dict_from_row(u)
                            poster_name = u.get('name', 'Anonymous')
                            poster_rating = float(u.get('rating', 5.0))
                except:
                    pass

                task_list.append({
                    'id': task['id'],
                    'title': task['title'],
                    'description': task['description'],
                    'category': task['category'],
                    'location': {
                        'lat': task['location_lat'],
                        'lng': task['location_lng'],
                        'address': task['location_address']
                    },
                    'price': normalize_repair_visit_price(task['category'], task['price']),
                    'service_charge': float(task.get('service_charge', 0)),
                    'postedBy': {
                        'id': task.get('posted_by'),
                        'name': poster_name,
                        'rating': poster_rating
                    },
                    'postedAt': task['posted_at'],
                    'expiresAt': task['expires_at'],
                    'status': task['status']
                })

            return jsonify({
                'success': True,
                'tasks': task_list,
                'pagination': {
                    'page': page,
                    'limit': limit,
                    'total': total,
                    'totalPages': (total + limit - 1) // limit if limit else 1
                }
            })
    except Exception as e:
        print(f"[SEARCH] Error: {e}")
        return jsonify({'success': False, 'message': 'Search failed'}), 500


# ========================================
# REPORT USER / BLOCK USER
# ========================================

@app.route('/api/user/<user_id>/report', methods=['POST'])
@require_auth
@rate_limit('5 per minute')
def report_user(user_id):
    """Report a user for violation"""
    data = request.get_json()
    reason = data.get('reason', '').strip()
    details = data.get('details', '').strip()
    task_id = data.get('taskId')

    if not reason:
        return jsonify({'success': False, 'message': 'Reason is required'}), 400

    valid_reasons = ['harassment', 'fraud', 'spam', 'inappropriate', 'fake_profile', 'no_show', 'other']
    if reason not in valid_reasons:
        return jsonify({'success': False, 'message': 'Invalid report reason'}), 400

    if len(details) > 2000:
        return jsonify({'success': False, 'message': 'Details too long (max 2000 chars)'}), 400

    if user_id == request.user_id:
        return jsonify({'success': False, 'message': 'You cannot report yourself'}), 400

    try:
        with get_db() as (cursor, conn):
            # Check target user exists
            cursor.execute(f'SELECT id FROM users WHERE id = {PH}', (user_id,))
            if not cursor.fetchone():
                return jsonify({'success': False, 'message': 'User not found'}), 404

            # Check for duplicate recent report
            cursor.execute(f'''
                SELECT id FROM user_reports
                WHERE reporter_id = {PH} AND reported_id = {PH}
                AND created_at > {PH}
            ''', (request.user_id, user_id,
                  (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=24)).isoformat()))
            if cursor.fetchone():
                return jsonify({'success': False, 'message': 'You already reported this user recently'}), 429

            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(f'''
                INSERT INTO user_reports (reporter_id, reported_id, reason, details, task_id, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (request.user_id, user_id, reason, details, task_id, now))

            # Notify admins via notification
            cursor.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', ('1', 'user_report', '🚨 New User Report',
                  f'User reported for: {reason}', 'unread', now))

        return jsonify({'success': True, 'message': 'Report submitted. We will review it shortly.'})
    except Exception as e:
        print(f"[REPORT] Error: {e}")
        return jsonify({'success': False, 'message': 'Failed to submit report'}), 500


@app.route('/api/user/<user_id>/block', methods=['POST'])
@require_auth
def block_user(user_id):
    """Block a user"""
    if user_id == request.user_id:
        return jsonify({'success': False, 'message': 'You cannot block yourself'}), 400

    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'SELECT id FROM users WHERE id = {PH}', (user_id,))
            if not cursor.fetchone():
                return jsonify({'success': False, 'message': 'User not found'}), 404

            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            try:
                cursor.execute(f'''
                    INSERT INTO user_blocks (blocker_id, blocked_id, created_at)
                    VALUES ({PH}, {PH}, {PH})
                ''', (request.user_id, user_id, now))
            except:
                return jsonify({'success': False, 'message': 'User already blocked'}), 409

        return jsonify({'success': True, 'message': 'User blocked successfully'})
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to block user'}), 500


@app.route('/api/user/<user_id>/unblock', methods=['POST'])
@require_auth
def unblock_user(user_id):
    """Unblock a user"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                DELETE FROM user_blocks WHERE blocker_id = {PH} AND blocked_id = {PH}
            ''', (request.user_id, user_id))
        return jsonify({'success': True, 'message': 'User unblocked'})
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to unblock user'}), 500


@app.route('/api/user/blocked', methods=['GET'])
@require_auth
def get_blocked_users():
    """Get list of blocked users"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT b.blocked_id, u.name, u.profile_photo, b.created_at
                FROM user_blocks b
                JOIN users u ON u.id = b.blocked_id
                WHERE b.blocker_id = {PH}
                ORDER BY b.created_at DESC
            ''', (request.user_id,))
            rows = [dict_from_row(r) for r in cursor.fetchall()]

        return jsonify({
            'success': True,
            'blocked': [{
                'userId': r['blocked_id'],
                'name': r['name'],
                'profilePhoto': r.get('profile_photo'),
                'blockedAt': r['created_at']
            } for r in rows]
        })
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to get blocked users'}), 500


# ========================================
# ADMIN: USER REPORTS MANAGEMENT
# ========================================

@app.route('/api/admin/reports', methods=['GET'])
@require_admin
def get_reports():
    """Get all user reports (admin)"""
    status = request.args.get('status', 'pending')
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT r.*, 
                       reporter.name as reporter_name,
                       reported.name as reported_name
                FROM user_reports r
                JOIN users reporter ON reporter.id = r.reporter_id
                JOIN users reported ON reported.id = r.reported_id
                WHERE r.status = {PH}
                ORDER BY r.created_at DESC
                LIMIT 100
            ''', (status,))
            rows = [dict_from_row(r) for r in cursor.fetchall()]

        return jsonify({'success': True, 'reports': rows})
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to load reports'}), 500


@app.route('/api/admin/reports/<int:report_id>/resolve', methods=['POST'])
@require_admin
def resolve_report(report_id):
    """Resolve a user report (admin)"""
    data = request.get_json()
    action = data.get('action', 'dismiss')  # dismiss, warn, suspend, ban
    admin_notes = data.get('notes', '')

    try:
        with get_db() as (cursor, conn):
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(f'''
                UPDATE user_reports SET status = 'resolved', admin_notes = {PH},
                resolved_by = {PH}, resolved_at = {PH}
                WHERE id = {PH}
            ''', (f'{action}: {admin_notes}', request.user_id, now, report_id))

            # Log admin action
            cursor.execute(f'''
                INSERT INTO admin_audit_log (admin_id, action, resource_type, resource_id, details, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (request.user_id, f'report_{action}', 'report', str(report_id), admin_notes, now))

        return jsonify({'success': True, 'message': f'Report resolved ({action})'})
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to resolve report'}), 500


# ========================================
# ADMIN: TASK CATEGORIES MANAGEMENT
# ========================================

@app.route('/api/categories', methods=['GET'])
def get_categories():
    """Get all active task categories"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute('''
                SELECT id, slug, name, icon, service_charge_percent, sort_order
                FROM task_categories
                WHERE is_active = TRUE
                ORDER BY sort_order ASC, name ASC
            ''')
            rows = cursor.fetchall()

            if not rows:
                # Return default categories if none exist in DB
                defaults = [
                    {'slug': 'household', 'name': 'Household Chores', 'icon': 'fas fa-home', 'service_charge_percent': 10},
                    {'slug': 'delivery', 'name': 'Delivery Services', 'icon': 'fas fa-truck', 'service_charge_percent': 8},
                    {'slug': 'cleaning', 'name': 'Cleaning Services', 'icon': 'fas fa-broom', 'service_charge_percent': 10},
                    {'slug': 'shopping', 'name': 'Shopping & Errands', 'icon': 'fas fa-shopping-bag', 'service_charge_percent': 8},
                    {'slug': 'repair', 'name': 'Repair & Maintenance', 'icon': 'fas fa-wrench', 'service_charge_percent': 12},
                    {'slug': 'moving', 'name': 'Moving & Packing', 'icon': 'fas fa-box', 'service_charge_percent': 15},
                    {'slug': 'petcare', 'name': 'Pet Care', 'icon': 'fas fa-paw', 'service_charge_percent': 10},
                    {'slug': 'other', 'name': 'Other', 'icon': 'fas fa-ellipsis-h', 'service_charge_percent': 10}
                ]
                return jsonify({'success': True, 'categories': defaults})

            categories = [dict_from_row(r) for r in rows]
            return jsonify({'success': True, 'categories': categories})
    except Exception as e:
        print(f"[CATEGORIES] Error: {e}")
        # Fallback defaults
        return jsonify({'success': True, 'categories': [
            {'slug': 'household', 'name': 'Household Chores', 'icon': 'fas fa-home', 'service_charge_percent': 10},
            {'slug': 'delivery', 'name': 'Delivery Services', 'icon': 'fas fa-truck', 'service_charge_percent': 8},
            {'slug': 'other', 'name': 'Other', 'icon': 'fas fa-ellipsis-h', 'service_charge_percent': 10}
        ]})


@app.route('/api/admin/categories', methods=['POST'])
@require_admin
def create_category():
    """Create a new task category (admin)"""
    data = request.get_json()
    name = html_escape(data.get('name', '').strip())
    slug = data.get('slug', '').strip().lower().replace(' ', '-')
    icon = data.get('icon', 'fas fa-tasks').strip()
    charge = data.get('service_charge_percent', 10)
    sort_order = data.get('sort_order', 0)

    if not name or not slug:
        return jsonify({'success': False, 'message': 'Name and slug are required'}), 400

    if len(slug) > 50 or len(name) > 100:
        return jsonify({'success': False, 'message': 'Name or slug too long'}), 400

    try:
        with get_db() as (cursor, conn):
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            cursor.execute(f'''
                INSERT INTO task_categories (slug, name, icon, service_charge_percent, sort_order, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (slug, name, icon, charge, sort_order, now))

            cursor.execute(f'''
                INSERT INTO admin_audit_log (admin_id, action, resource_type, resource_id, details, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (request.user_id, 'create_category', 'category', slug, f'Created: {name}', now))

        return jsonify({'success': True, 'message': f'Category "{name}" created'})
    except Exception as e:
        return jsonify({'success': False, 'message': 'Category slug already exists or creation failed'}), 400


@app.route('/api/admin/categories/<int:category_id>', methods=['PUT'])
@require_admin
def update_category(category_id):
    """Update a task category (admin)"""
    data = request.get_json()
    try:
        with get_db() as (cursor, conn):
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            updates = []
            params = []
            for field in ['name', 'icon', 'service_charge_percent', 'sort_order', 'is_active']:
                if field in data:
                    updates.append(f"{field} = {PH}")
                    val = data[field]
                    if field == 'name':
                        val = html_escape(str(val).strip())
                    params.append(val)

            if not updates:
                return jsonify({'success': False, 'message': 'No fields to update'}), 400

            updates.append(f"updated_at = {PH}")
            params.append(now)
            params.append(category_id)

            cursor.execute(f'''
                UPDATE task_categories SET {", ".join(updates)} WHERE id = {PH}
            ''', tuple(params))

        return jsonify({'success': True, 'message': 'Category updated'})
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to update category'}), 500


@app.route('/api/admin/categories/<int:category_id>', methods=['DELETE'])
@require_admin
def delete_category(category_id):
    """Soft-delete a task category (admin)"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'UPDATE task_categories SET is_active = FALSE WHERE id = {PH}', (category_id,))
        return jsonify({'success': True, 'message': 'Category disabled'})
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to delete category'}), 500


# ========================================
# EMAIL NOTIFICATIONS FOR KEY EVENTS
# ========================================

def send_event_email(to_email, to_name, subject, body_html):
    """Send transactional email for key platform events"""
    if not config.SENDGRID_API_KEY:
        print(f"⚠️ SendGrid not configured — skipping email to {to_email}")
        return False
    try:
        from sendgrid import SendGridAPIClient
        from sendgrid.helpers.mail import Mail
        message = Mail(
            from_email=config.FROM_EMAIL,
            to_emails=to_email,
            subject=f'{config.APP_NAME} - {subject}',
            html_content=f'''
                <div style="font-family:Arial,sans-serif;max-width:520px;margin:auto;padding:24px;border:1px solid #e2e8f0;border-radius:12px;">
                    <div style="text-align:center;margin-bottom:16px;">
                        <h2 style="color:#6366f1;margin:0;">Workmate4u</h2>
                    </div>
                    <p>Hi {html_escape(to_name)},</p>
                    {body_html}
                    <hr style="border:none;border-top:1px solid #e2e8f0;margin:20px 0;">
                    <p style="color:#888;font-size:12px;text-align:center;">
                        You're receiving this because you have an account on Workmate4u.<br>
                        <a href="https://www.workmate4u.com" style="color:#6366f1;">www.workmate4u.com</a>
                    </p>
                </div>
            '''
        )
        sg = SendGridAPIClient(config.SENDGRID_API_KEY)
        sg.send(message)
        print(f"📧 Event email sent to {to_email}: {subject}")
        return True
    except Exception as e:
        print(f"⚠️ Event email failed for {to_email}: {e}")
        return False


def notify_task_accepted_email(poster_id, helper_name, task_title):
    """Email poster when their task is accepted"""
    try:
        user = get_user_by_id(poster_id)
        if user:
            send_event_email(user['email'], user['name'],
                'Your Task Was Accepted! ✅',
                f'<p>Great news! <strong>{html_escape(helper_name)}</strong> has accepted your task:</p>'
                f'<div style="background:#f0f0ff;padding:12px;border-radius:8px;margin:12px 0;">'
                f'<strong>{html_escape(task_title)}</strong></div>'
                f'<p>You can chat with them to discuss details.</p>')
    except Exception as e:
        print(f"⚠️ notify_task_accepted_email error: {e}")


def notify_task_completed_email(poster_id, helper_name, task_title, task_amount, service_charge, poster_fee, total_cost, task_id=None):
    """Email poster when task is completed with price breakdown and Pay Now button"""
    try:
        user = get_user_by_id(poster_id)
        if user:
            breakdown_html = (
                f'<p><strong>{html_escape(helper_name)}</strong> has completed your task:</p>'
                f'<div style="background:#f9fafb;border:1px solid #e5e7eb;border-radius:10px;padding:16px;margin:16px 0;">'
                f'<h3 style="margin:0 0 12px 0;color:#374151;font-size:16px;">{html_escape(task_title)}</h3>'
                f'<table style="width:100%;border-collapse:collapse;font-size:14px;">'
                f'<tr style="border-bottom:1px solid #f3f4f6;">'
                f'<td style="padding:8px 0;color:#6b7280;">Budget</td>'
                f'<td style="padding:8px 0;text-align:right;font-weight:600;color:#111827;">₹{task_amount:.2f}</td></tr>'
            )
            if service_charge > 0:
                breakdown_html += (
                    f'<tr style="border-bottom:1px solid #f3f4f6;">'
                    f'<td style="padding:8px 0;color:#6b7280;">Service Charge</td>'
                    f'<td style="padding:8px 0;text-align:right;font-weight:600;color:#d97706;">+₹{service_charge:.2f}</td></tr>'
                )
            if poster_fee > 0:
                breakdown_html += (
                    f'<tr style="border-bottom:1px solid #f3f4f6;">'
                    f'<td style="padding:8px 0;color:#6b7280;">Platform Fee & GST (Flat ₹12)</td>'
                    f'<td style="padding:8px 0;text-align:right;font-weight:600;color:#d97706;">+₹{poster_fee:.2f}</td></tr>'
                )
            breakdown_html += (
                f'<tr>'
                f'<td style="padding:10px 0;color:#111827;font-weight:700;font-size:16px;">Total to Pay</td>'
                f'<td style="padding:10px 0;text-align:right;font-weight:800;font-size:16px;color:#dc2626;">₹{total_cost:.2f}</td></tr>'
                f'</table></div>'
                f'<div style="text-align:center;margin:20px 0 8px 0;">'
                f'<a href="https://www.workmate4u.com/index.html?pay={task_id}" '
                f'style="display:inline-block;background:#6366f1;color:#ffffff;padding:14px 36px;'
                f'border-radius:8px;text-decoration:none;font-weight:700;font-size:15px;">'
                f'💳 Pay Now</a></div>'
                f'<p style="color:#6b7280;font-size:12px;text-align:center;margin-top:8px;">'
                f'Log in to your account and approve the payment from your wallet.</p>'
            )
            send_event_email(user['email'], user['name'],
                'Task Completed! 🎉', breakdown_html)
    except Exception as e:
        print(f"⚠️ notify_task_completed_email error: {e}")


def notify_payment_received_email(helper_id, task_title, amount, task_amount=0, service_charge=0, commission=0):
    """Email helper when they receive payment with earnings breakdown"""
    try:
        user = get_user_by_id(helper_id)
        if user:
            breakdown_html = (
                f'<p>Great news! You\'ve been paid for completing:</p>'
                f'<div style="background:#f9fafb;border:1px solid #e5e7eb;border-radius:10px;padding:16px;margin:16px 0;">'
                f'<h3 style="margin:0 0 12px 0;color:#374151;font-size:16px;">{html_escape(task_title)}</h3>'
                f'<table style="width:100%;border-collapse:collapse;font-size:14px;">'
                f'<tr style="border-bottom:1px solid #f3f4f6;">'
                f'<td style="padding:8px 0;color:#6b7280;">Task Price</td>'
                f'<td style="padding:8px 0;text-align:right;font-weight:600;color:#111827;">₹{task_amount:.2f}</td></tr>'
            )
            if service_charge > 0:
                breakdown_html += (
                    f'<tr style="border-bottom:1px solid #f3f4f6;">'
                    f'<td style="padding:8px 0;color:#6b7280;">Service Charge</td>'
                    f'<td style="padding:8px 0;text-align:right;font-weight:600;color:#d97706;">+₹{service_charge:.2f}</td></tr>'
                )
            total_task_val = task_amount + service_charge
            breakdown_html += (
                f'<tr style="border-bottom:1px solid #f3f4f6;">'
                f'<td style="padding:8px 0;color:#6b7280;font-weight:700;">Task Value</td>'
                f'<td style="padding:8px 0;text-align:right;font-weight:700;color:#111827;">₹{total_task_val:.2f}</td></tr>'
                f'<tr style="border-bottom:1px solid #f3f4f6;">'
                f'<td style="padding:8px 0;color:#6b7280;">Platform Commission</td>'
                f'<td style="padding:8px 0;text-align:right;font-weight:600;color:#dc2626;">-₹{commission:.2f}</td></tr>'
                f'<tr>'
                f'<td style="padding:10px 0;color:#059669;font-weight:700;font-size:16px;">Your Earnings</td>'
                f'<td style="padding:10px 0;text-align:right;font-weight:800;font-size:16px;color:#059669;">₹{amount:.2f}</td></tr>'
                f'</table></div>'
                f'<p style="color:#374151;">The money has been added to your wallet. You can withdraw anytime.</p>'
            )
            send_event_email(user['email'], user['name'],
                'Payment Received! 💰', breakdown_html)
    except Exception as e:
        print(f"⚠️ notify_payment_received_email error: {e}")


def notify_withdrawal_processed_email(user_id, amount, status):
    """Email user when withdrawal is processed"""
    try:
        user = get_user_by_id(user_id)
        if user:
            if status == 'completed':
                send_event_email(user['email'], user['name'],
                    'Withdrawal Processed! 🏦',
                    f'<p>Your withdrawal of <strong>₹{amount}</strong> has been processed and sent to your bank account.</p>'
                    f'<p>It may take 1-3 business days to reflect in your account.</p>')
            else:
                send_event_email(user['email'], user['name'],
                    'Withdrawal Update',
                    f'<p>Your withdrawal request of <strong>₹{amount}</strong> status: <strong>{status}</strong></p>')
    except Exception as e:
        print(f"⚠️ notify_withdrawal_email error: {e}")


def notify_account_suspended_email(user_id, reason):
    """Email user when account is suspended"""
    try:
        user = get_user_by_id(user_id)
        if user:
            send_event_email(user['email'], user['name'],
                'Account Suspended ⚠️',
                f'<p>Your account has been suspended.</p>'
                f'<p><strong>Reason:</strong> {html_escape(reason or "Policy violation")}</p>'
                f'<p>If you believe this is an error, please contact support.</p>')
    except Exception as e:
        print(f"⚠️ notify_suspended_email error: {e}")


# ========================================
# USER VERIFICATION / KYC
# ========================================

@app.route('/api/document/scan-verify', methods=['POST'])
@require_auth
def api_scan_verify_document():
    """Scan uploaded ID/KYC document and verify it matches selected document type & entered number."""
    data = request.get_json(silent=True) or {}
    doc_type = (data.get('docType') or data.get('documentType') or '').strip()
    doc_number = (data.get('docNumber') or data.get('documentNumber') or '').strip()
    doc_image = (
        data.get('docImage')
        or data.get('documentImage')
        or data.get('documentImageFront')
        or data.get('image')
        or ''
    ).strip()

    fmt_ok, norm_num, fmt_err = _validate_gov_id_format(doc_type, doc_number)
    if not fmt_ok:
        return jsonify({
            'ok': False,
            'success': False,
            'verified': False,
            'mismatch': True,
            'ocrStatus': 'invalid_format',
            'message': fmt_err,
        }), 400

    res = _scan_and_verify_document_image(doc_image, doc_type, norm_num)
    if not res['ok']:
        return jsonify({
            'ok': False,
            'success': False,
            'verified': False,
            'mismatch': True,
            'ocrStatus': res['ocrStatus'],
            'detectedType': res['detectedType'],
            'detectedNumber': res['detectedNumber'],
            'message': res['note'],
        }), 422

    return jsonify({
        'ok': True,
        'success': True,
        'verified': res['ocrStatus'] == 'matched',
        'mismatch': False,
        'ocrStatus': res['ocrStatus'],
        'detectedType': res['detectedType'],
        'detectedNumber': res['detectedNumber'],
        'message': res['note'],
    })


@app.route('/api/user/kyc/submit', methods=['POST'])
@require_auth
def submit_kyc():
    """Submit KYC document for verification (with anti-fraud checks).
    Accepts two request formats:
      - multipart/form-data (mobile app): files in 'documentImageFront' / 'documentImageBack'
      - application/json     (website):   base64 data URIs in JSON body
    Images are always stored as 'data:<mime>;base64,<b64>' so the admin panel
    can render them directly with <img src="..."> without triggering 414 errors.
    """
    import base64 as _b64

    def _file_to_data_uri(field_name):
        """Convert a multipart file field to a base64 data URI string."""
        f = request.files.get(field_name)
        if not f:
            return ''
        raw = f.read()
        if not raw:
            return ''
        mime = (f.content_type or 'image/jpeg').split(';')[0].strip() or 'image/jpeg'
        return f'data:{mime};base64,{_b64.b64encode(raw).decode()}'

    content_type = request.content_type or ''
    if 'multipart/form-data' in content_type:
        # Mobile app sends binary files via multipart — convert to data URIs for DB storage
        doc_type = (request.form.get('documentType') or '').strip()
        doc_number = (request.form.get('documentNumber') or '').strip()
        pan_number_extra = (request.form.get('panNumber') or '').strip().upper()
        acknowledged = request.form.get('acknowledged', 'false').lower() in ('true', '1', 'yes')
        doc_image_front = _file_to_data_uri('documentImageFront')
        doc_image_back = _file_to_data_uri('documentImageBack')
        pan_image_front_extra = _file_to_data_uri('panImageFront')
    else:
        # Website sends JSON with base64 data URI strings
        data = request.get_json() or {}
        doc_type = (data.get('documentType') or '').strip()
        doc_number = (data.get('documentNumber') or '').strip()
        pan_number_extra = (data.get('panNumber') or '').strip().upper()
        # Accept new front/back fields; fall back to legacy documentImage field
        doc_image_front = data.get('documentImageFront') or data.get('documentImage', '')
        doc_image_back = data.get('documentImageBack') or ''
        pan_image_front_extra = (data.get('panImageFront') or '').strip()
        if doc_image_front:
            doc_image_front = doc_image_front.strip()
        if doc_image_back:
            doc_image_back = doc_image_back.strip()
        # Ensure stored value always has the data URI prefix so <img src> renders inline
        def _ensure_data_uri(s):
            if s and not s.startswith('data:'):
                return f'data:image/jpeg;base64,{s}'
            return s
        doc_image_front = _ensure_data_uri(doc_image_front)
        doc_image_back = _ensure_data_uri(doc_image_back)
        pan_image_front_extra = _ensure_data_uri(pan_image_front_extra)
        acknowledged = bool(data.get('acknowledged'))

    user_row = get_user_by_id(request.user_id)
    if is_confirmed_underage_user(user_row):
        return jsonify({'success': False, 'message': MIN_AGE_ERROR_MESSAGE}), 403

    # Mandatory legal declaration (acts as legal evidence in case of fraud)
    if not acknowledged:
        return jsonify({
            'success': False,
            'message': 'You must accept the legal declaration that the documents are genuine and belong to you. Submitting fake or stolen documents is a punishable offence under the IT Act and IPC §420.',
            'needsAcknowledge': True
        }), 400

    valid_types = ['aadhaar', 'pan', 'driving_license']
    if doc_type not in valid_types:
        return jsonify({'success': False, 'message': 'Voter ID is removed. Please select Aadhaar Card or PAN Card.'}), 400

    if not doc_number or len(doc_number) < 6 or len(doc_number) > 20:
        return jsonify({'success': False, 'message': 'Invalid document number'}), 400

    if not doc_image_front:
        return jsonify({'success': False, 'message': 'Please upload the front side of the document'}), 400

    if doc_type == 'aadhaar' and not doc_image_back:
        return jsonify({'success': False, 'message': 'Please upload the back side of your Aadhaar card'}), 400

    # Validate image sizes (max 5MB each; base64 overhead ~33%)
    if len(doc_image_front) > 7_000_000:
        return jsonify({'success': False, 'message': 'Front image too large (max 5MB)'}), 400
    if doc_image_back and len(doc_image_back) > 7_000_000:
        return jsonify({'success': False, 'message': 'Back image too large (max 5MB)'}), 400

    # Format validation (PAN, Aadhaar Verhoeff, DL)
    import re
    fmt_ok, doc_number_norm, fmt_err = _validate_gov_id_format(doc_type, doc_number)
    if not fmt_ok:
        return jsonify({'success': False, 'message': fmt_err}), 400

    pan_extra_norm = ''
    is_partner_kyc = (
        getattr(request, 'app_type', None) == 'partner'
        or getattr(request, 'app_role', None) == 'partner'
    )
    if is_partner_kyc or pan_number_extra:
        if doc_type != 'aadhaar' and is_partner_kyc and not (user_row and user_row.get('aadhaar_number')):
            return jsonify({'success': False, 'message': 'Both Aadhaar Card (number, front & back) and PAN Card (number & front) are mandatory for Partner KYC.'}), 400
        if (is_partner_kyc and doc_type == 'aadhaar') and (not pan_number_extra or not pan_image_front_extra):
            return jsonify({'success': False, 'message': 'Please also enter your PAN Card number and upload your PAN Card front photo.'}), 400
        if pan_number_extra:
            fmt_ok_p, pan_extra_norm, fmt_err_p = _validate_gov_id_format('pan', pan_number_extra)
            if not fmt_ok_p:
                return jsonify({'success': False, 'message': fmt_err_p}), 400
            if not pan_image_front_extra:
                return jsonify({'success': False, 'message': 'Please upload the front photo of your PAN Card.'}), 400
            if len(pan_image_front_extra) > 7_000_000:
                return jsonify({'success': False, 'message': 'PAN front image too large (max 5MB)'}), 400
            scan_pan = _scan_and_verify_document_image(pan_image_front_extra, 'pan', pan_extra_norm)
            if not scan_pan['ok']:
                return jsonify({'success': False, 'message': scan_pan['note'], 'ocrStatus': scan_pan['ocrStatus'], 'mismatch': True}), 400

    # Document image cross-type / number OCR check (blocks wrong doc uploaded e.g. Aadhaar inside PAN)
    scan_res = _scan_and_verify_document_image(doc_image_front, doc_type, doc_number_norm)
    if not scan_res['ok']:
        return jsonify({
            'success': False,
            'message': scan_res['note'],
            'ocrStatus': scan_res['ocrStatus'],
            'mismatch': True,
        }), 400

    _ensure_kyc_columns()

    # 24-hour rejection cooldown check
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f"SELECT kyc_status, kyc_rejected_at, kyc_flag_reason FROM users WHERE id = {PH}", (request.user_id,))
            u_row = cursor.fetchone()
            if u_row:
                u_data = dict_from_row(u_row)
                if u_data.get('kyc_status') == 'rejected' and u_data.get('kyc_rejected_at'):
                    rej_at = u_data['kyc_rejected_at']
                    if isinstance(rej_at, str):
                        try:
                            rej_at = datetime.datetime.fromisoformat(rej_at.replace('Z', '+00:00'))
                        except Exception:
                            rej_at = None
                    if rej_at:
                        now_utc = datetime.datetime.now(datetime.timezone.utc)
                        if rej_at.tzinfo is None:
                            rej_at = rej_at.replace(tzinfo=datetime.timezone.utc)
                        diff = (rej_at + datetime.timedelta(hours=24)) - now_utc
                        if diff.total_seconds() > 0:
                            rem_secs = int(diff.total_seconds())
                            hrs = rem_secs // 3600
                            mins = (rem_secs % 3600) // 60
                            rem_text = f"{hrs}h {mins}m" if hrs > 0 else f"{mins}m"
                            reason_text = u_data.get('kyc_flag_reason') or 'Document criteria not met'
                            return jsonify({
                                'success': False,
                                'message': f'Your previous KYC was rejected ({reason_text}). You can reapply after 24 hours. Remaining time: {rem_text}.',
                                'cooldownActive': True,
                                'remainingSeconds': rem_secs,
                                'rejectionReason': reason_text,
                                'rejectedAt': rej_at.isoformat()
                            }), 400
    except Exception as ce:
        print(f"[KYC Cooldown Check] {ce}")

    # Image quality check (soft — flags for review, doesn't reject)
    flags = []
    q_ok_front, q_reason_front = _kyc_image_quality_check(doc_image_front)
    if not q_ok_front:
        flags.append(f'front: {q_reason_front}')
    if doc_image_back:
        q_ok_back, q_reason_back = _kyc_image_quality_check(doc_image_back)
        if not q_ok_back:
            flags.append(f'back: {q_reason_back}')

    # Duplicate-image hash detection (anti-fraud: same Aadhaar scan reused by different account)
    front_hash = _hash_kyc_image(doc_image_front)
    back_hash = _hash_kyc_image(doc_image_back) if doc_image_back else None
    duplicate_user_id = None
    try:
        with get_db() as (cursor, conn):
            for h in [x for x in (front_hash, back_hash) if x]:
                cursor.execute(
                    f"SELECT id FROM users WHERE kyc_document_image_hash = {PH} AND id != {PH} LIMIT 1",
                    (h, request.user_id),
                )
                row = cursor.fetchone()
                if row:
                    duplicate_user_id = row[0] if not isinstance(row, dict) else row.get('id')
                    break
            # Same document number used by another account in the SAME role/category
            # (1 Poster + 1 account per Partner category is allowed with the same Aadhaar/PAN).
            target_cat = (user_row.get('partner_category') if user_row else None) if is_partner_kyc else None
            ok_dup, dup_msg = _check_identity_duplicates(
                cursor,
                request.user_id,
                aadhaar_number=doc_number_norm if doc_type == 'aadhaar' else '',
                pan_number=pan_extra_norm or (doc_number_norm if doc_type == 'pan' else ''),
                app_type=('partner' if is_partner_kyc else 'poster'),
                target_category=target_cat,
                check_phone=False,
            )
            num_dup = None if ok_dup else dup_msg
    except Exception as _e:
        print(f"[KYC SUBMIT] dup-check failed: {_e}")
        num_dup = None

    def _cleanup_unverified_partner_onboarding(cursor_obj):
        """Remove unverified Store/Vehicle/Physical onboarding rows when Partner KYC is rejected/duplicate."""
        if not is_partner_kyc:
            return
        uid_str = str(request.user_id)
        for sql_stmt, sql_params in (
            (
                f"DELETE FROM store_products WHERE store_id IN (SELECT id FROM partner_stores WHERE CAST(owner_partner_id AS VARCHAR) = {PH} AND is_verified = FALSE)",
                (uid_str,),
            ),
            (
                f"DELETE FROM partner_stores WHERE CAST(owner_partner_id AS VARCHAR) = {PH} AND is_verified = FALSE",
                (uid_str,),
            ),
            (
                f"DELETE FROM partner_vehicles WHERE CAST(partner_id AS VARCHAR) = {PH} AND LOWER(COALESCE(status, 'pending')) = 'pending'",
                (uid_str,),
            ),
            (
                f"DELETE FROM physical_onboarding_requests WHERE CAST(user_id AS VARCHAR) = {PH} AND LOWER(COALESCE(status, 'pending')) = 'pending'",
                (uid_str,),
            ),
            (
                f"DELETE FROM partner_skill_verifications WHERE CAST(partner_id AS VARCHAR) = {PH} AND LOWER(COALESCE(status, 'pending')) = 'pending'",
                (uid_str,),
            ),
            (
                f"UPDATE users SET partner_onboarding_status = 'none', partner_onboarding_submitted_at = NULL WHERE id = {PH} AND LOWER(COALESCE(partner_onboarding_status, 'none')) = 'pending'",
                (request.user_id,),
            ),
        ):
            try:
                cursor_obj.execute(sql_stmt, sql_params)
            except Exception:
                pass

    if duplicate_user_id:
        # Hard reject — same image already submitted by another user
        try:
            with get_db() as (cursor, conn):
                _cleanup_unverified_partner_onboarding(cursor)
                cursor.execute(
                    f"UPDATE users SET kyc_status = 'rejected', kyc_flag_reason = {PH} WHERE id = {PH}",
                    (f'Duplicate document image (also used by user {duplicate_user_id})', request.user_id),
                )
                now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                cursor.execute(f'''
                    INSERT INTO notifications (user_id, notification_type, title, message, status, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                ''', ('1', 'kyc_request', '🚨 KYC Fraud Alert',
                      f'User {request.user_id} tried to submit a document image already used by user {duplicate_user_id}. Auto-rejected.',
                      'unread', now))
        except Exception:
            pass
        return jsonify({
            'success': False,
            'message': 'This document has already been submitted by another account. Submitting another person\'s documents is fraud and has been reported. If this is a mistake, contact support.',
            'fraudDetected': True
        }), 409

    if num_dup:
        try:
            with get_db() as (cursor, conn):
                _cleanup_unverified_partner_onboarding(cursor)
        except Exception:
            pass
        return jsonify({
            'success': False,
            'message': str(num_dup),
        }), 409

    # OCR: extract document number from front image and compare with entered number
    ocr_number, ocr_status = _ocr_extract_document_number(doc_image_front, doc_type)

    if ocr_status == 'unavailable':
        # Tesseract not available on this deployment — fall back to manual review
        final_status = 'pending'
        ocr_flag = 'OCR unavailable; admin must verify number matches image'
    elif ocr_number is None:
        # OCR ran but couldn't find a recognisable number in the image
        final_status = 'pending'
        ocr_flag = 'OCR could not read document number from image; admin verification required'
    elif ocr_number == doc_number_norm:
        # Numbers match: Poster KYC can auto-verify if image quality is clean,
        # whereas Partner KYC MUST ALWAYS go to Admin Panel -> Partner Onboarding review.
        final_status = 'pending' if (flags or is_partner_kyc) else 'verified'
        ocr_flag = 'OCR matched; awaiting Partner Onboarding admin approval' if (is_partner_kyc and not flags) else None
    else:
        # Mismatch: the number typed doesn't match the number on the document
        final_status = 'pending'
        ocr_flag = f'Number mismatch: entered {doc_number_norm}, found in image {ocr_number}'

    all_flags = flags + ([ocr_flag] if ocr_flag else [])
    flag_reason_text = '; '.join(all_flags) if all_flags else None

    try:
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        with get_db() as (cursor, conn):
            aadhaar_col = doc_number_norm if doc_type == 'aadhaar' else None
            aadhaar_f_col = doc_image_front if doc_type == 'aadhaar' else None
            aadhaar_b_col = doc_image_back if doc_type == 'aadhaar' else None
            pan_col = pan_extra_norm or (doc_number_norm if doc_type == 'pan' else None)
            pan_f_col = pan_image_front_extra or (doc_image_front if doc_type == 'pan' else None)
            existing_scope = str((user_row or {}).get('kyc_app_scope') or '').strip().lower()
            new_scope = 'partner' if is_partner_kyc else 'poster'
            if existing_scope and existing_scope != new_scope:
                new_scope = 'both'
            cursor.execute(f'''
                UPDATE users SET kyc_document_type = {PH}, kyc_document_number = {PH},
                kyc_document_image = {PH}, kyc_document_image_back = {PH},
                kyc_document_image_hash = {PH},
                kyc_app_scope = {PH},
                aadhaar_number = COALESCE({PH}, aadhaar_number),
                aadhaar_front_image = COALESCE({PH}, aadhaar_front_image),
                aadhaar_back_image = COALESCE({PH}, aadhaar_back_image),
                pan_number = COALESCE({PH}, pan_number),
                pan_front_image = COALESCE({PH}, pan_front_image),
                kyc_status = {PH}, kyc_verified_at = {PH},
                kyc_flag_reason = {PH}, kyc_acknowledged_at = {PH},
                partner_onboarding_status = CASE WHEN {PH} AND COALESCE(partner_onboarding_status, 'none') IN ('none', 'rejected', '') THEN 'pending' ELSE partner_onboarding_status END,
                partner_onboarding_submitted_at = CASE WHEN {PH} AND partner_onboarding_submitted_at IS NULL THEN {PH} ELSE partner_onboarding_submitted_at END
                WHERE id = {PH}
            ''', (doc_type, doc_number_norm, doc_image_front, doc_image_back or None,
                  front_hash,
                  new_scope,
                  aadhaar_col, aadhaar_f_col, aadhaar_b_col, pan_col, pan_f_col,
                  final_status, (now if final_status == 'verified' else None),
                  flag_reason_text, now,
                  bool(is_partner_kyc), bool(is_partner_kyc), now,
                  request.user_id))

            # Notify user
            if final_status == 'verified':
                user_msg = '✅ Your KYC has been verified automatically. Your identity is confirmed!'
            else:
                user_msg = '📝 KYC received. Our team will review your documents shortly (usually within 24 hours).'
            cursor.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (request.user_id, 'kyc_result', 'KYC Verification Update', user_msg, 'unread', now))

            # Admin notification (route Partner KYC strictly to Partner Onboarding, never Poster KYC)
            if is_partner_kyc:
                admin_notif_type = 'partner_onboarding_kyc'
                admin_title = '🏪 Partner Onboarding KYC Submitted'
                admin_msg = f'Partner {request.user_id} submitted {doc_type} ({doc_number_norm}) — {flag_reason_text or "Ready for Partner Onboarding review."}'
            elif final_status == 'verified':
                admin_notif_type = 'kyc_request'
                admin_title = '✅ KYC Auto-Verified'
                admin_msg = f'User {request.user_id} submitted {doc_type} ({doc_number_norm}) — OCR matched, auto-approved.'
            else:
                admin_notif_type = 'kyc_request'
                admin_title = '⚠️ KYC Needs Review'
                admin_msg = f'User {request.user_id} submitted {doc_type} ({doc_number_norm}) — {flag_reason_text}'
            cursor.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', ('1', admin_notif_type, admin_title, admin_msg, 'unread', now))

        if final_status == 'verified':
            return jsonify({'success': True, 'message': 'KYC verified successfully! Your identity has been confirmed.', 'status': 'verified'})
        return jsonify({'success': True, 'message': 'KYC submitted. Our team will review and approve within 24 hours.', 'status': 'pending'})
    except Exception as e:
        print(f"[KYC SUBMIT] Error: {e}")
        return jsonify({'success': False, 'message': 'Failed to submit KYC'}), 500


@app.route('/api/user/kyc/status', methods=['GET'])
@require_auth
def get_kyc_status():
    """Get KYC verification status"""
    _ensure_kyc_columns()
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT kyc_status, kyc_document_type, kyc_document_number, kyc_verified_at,
                       phone_verified, email_verified, kyc_flag_reason, kyc_rejected_at,
                       CASE WHEN kyc_document_image IS NOT NULL THEN TRUE ELSE FALSE END AS has_image
                FROM users WHERE id = {PH}
            ''', (request.user_id,))
            row = cursor.fetchone()

        if not row:
            return jsonify({'success': False, 'message': 'User not found'}), 404

        row = dict_from_row(row)
        has_image = bool(row.get('has_image'))

        can_reapply = True
        remaining_seconds = 0
        rej_at = row.get('kyc_rejected_at')
        if row.get('kyc_status') == 'rejected' and rej_at:
            if isinstance(rej_at, str):
                try:
                    rej_at = datetime.datetime.fromisoformat(rej_at.replace('Z', '+00:00'))
                except Exception:
                    rej_at = None
            if rej_at:
                now_utc = datetime.datetime.now(datetime.timezone.utc)
                if rej_at.tzinfo is None:
                    rej_at = rej_at.replace(tzinfo=datetime.timezone.utc)
                diff = (rej_at + datetime.timedelta(hours=24)) - now_utc
                if diff.total_seconds() > 0:
                    can_reapply = False
                    remaining_seconds = int(diff.total_seconds())

        return jsonify({
            'success': True,
            'kyc': {
                'status': row.get('kyc_status', 'none'),
                'documentType': row.get('kyc_document_type'),
                'documentNumber': row.get('kyc_document_number'),
                'hasDocumentImage': has_image,
                'verifiedAt': row.get('kyc_verified_at'),
                'rejectedAt': row.get('kyc_rejected_at').isoformat() if hasattr(row.get('kyc_rejected_at'), 'isoformat') else (str(row.get('kyc_rejected_at')) if row.get('kyc_rejected_at') else None),
                'phoneVerified': bool(row.get('phone_verified')),
                'emailVerified': bool(row.get('email_verified')),
                'flagReason': row.get('kyc_flag_reason'),
                'canReapply': can_reapply,
                'remainingSeconds': remaining_seconds
            }
        })
    except Exception as e:
        print(f"[KYC STATUS] Error: {e}")
        return jsonify({'success': False, 'message': 'Failed to get KYC status'}), 500


@app.route('/api/admin/kyc/pending', methods=['GET'])
@require_admin
def admin_list_pending_kyc():
    """Admin: list all KYC submissions awaiting review."""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT id, name, phone, email, kyc_document_type, kyc_document_number,
                       kyc_status, kyc_verified_at, kyc_acknowledged_at, kyc_flag_reason
                FROM users
                WHERE kyc_status IN ('pending', 'rejected')
                ORDER BY kyc_acknowledged_at DESC NULLS LAST
            ''')
            rows = cursor.fetchall()
        return jsonify({
            'success': True,
            'submissions': [
                {
                    'userId': dict_from_row(r).get('id'),
                    'name': dict_from_row(r).get('name'),
                    'phone': dict_from_row(r).get('phone'),
                    'email': dict_from_row(r).get('email'),
                    'documentType': dict_from_row(r).get('kyc_document_type'),
                    'documentNumber': dict_from_row(r).get('kyc_document_number'),
                    'status': dict_from_row(r).get('kyc_status'),
                    'acknowledgedAt': dict_from_row(r).get('kyc_acknowledged_at'),
                    'flagReason': dict_from_row(r).get('kyc_flag_reason'),
                }
                for r in rows
            ]
        })
    except Exception as e:
        print(f'[ADMIN KYC LIST] {e}')
        return jsonify({'success': False, 'message': 'Failed to load KYC submissions'}), 500


@app.route('/api/admin/user/<user_id>/kyc', methods=['GET'])
@require_admin
def admin_get_user_kyc(user_id):
    """Admin: get user KYC details including document image"""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT name, email, kyc_status, kyc_document_type, kyc_document_number,
                       kyc_document_image, kyc_document_image_back, kyc_verified_at,
                       kyc_acknowledged_at, kyc_flag_reason
                FROM users WHERE id = {PH}
            ''', (user_id,))
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'User not found'}), 404
            user_data = dict_from_row(row)

        return jsonify({
            'success': True,
            'user': {
                'name': user_data.get('name'),
                'email': user_data.get('email'),
                'kycStatus': user_data.get('kyc_status', 'none'),
                'documentType': user_data.get('kyc_document_type'),
                'documentNumber': user_data.get('kyc_document_number'),
                'documentImageFront': user_data.get('kyc_document_image'),
                'documentImageBack': user_data.get('kyc_document_image_back'),
                'verifiedAt': user_data.get('kyc_verified_at'),
                'acknowledgedAt': user_data.get('kyc_acknowledged_at'),
                'flagReason': user_data.get('kyc_flag_reason'),
            }
        })
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to get KYC details'}), 500


@app.route('/api/admin/kyc/<user_id>/verify', methods=['POST'])
@require_admin
def admin_verify_kyc(user_id):
    """Admin: approve or reject KYC (admin)"""
    data = request.get_json()
    action = data.get('action', 'approve')  # approve or reject
    reject_reason = (data.get('reason') or '').strip()

    try:
        with get_db() as (cursor, conn):
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            if action == 'approve':
                cursor.execute(f'''
                    UPDATE users SET kyc_status = 'verified', kyc_verified_at = {PH}, kyc_flag_reason = NULL, kyc_rejected_at = NULL
                    WHERE id = {PH}
                ''', (now, user_id))
                msg = '✅ Your KYC verification has been approved!'
                notif_title = 'KYC Verification Approved'
            else:
                flag = reject_reason or 'Document verification failed. Please ensure clear, matching documents.'
                cursor.execute(f'''
                    UPDATE users SET kyc_status = 'rejected', kyc_flag_reason = {PH}, kyc_rejected_at = {PH}
                    WHERE id = {PH}
                ''', (flag, now, user_id))
                msg = f'❌ Your KYC was rejected: {flag}. You can reapply after 24 hours.'
                notif_title = 'KYC Verification Rejected'

            cursor.execute(f'''
                INSERT INTO notifications (user_id, notification_type, title, message, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (user_id, 'kyc_result', notif_title, msg, 'unread', now))

            cursor.execute(f'''
                INSERT INTO admin_audit_log (admin_id, action, resource_type, resource_id, details, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            ''', (request.user_id, f'kyc_{action}', 'user', user_id, f'KYC {action}d', now))

        return jsonify({'success': True, 'message': f'KYC {action}d for user {user_id}'})
    except Exception as e:
        return jsonify({'success': False, 'message': 'Failed to process KYC'}), 500


# ========================================
# HELPER PHYSICAL ONBOARDING & VERIFICATION
# ========================================

_physical_onboarding_ensured = False

def _safe_insert_verification_notif(cursor, user_id, notif_type, title, message, now):
    """Insert a helper verification notification inside a SAVEPOINT so FK/schema warnings never abort PostgreSQL tx."""
    try:
        if PH == '%s':
            cursor.execute('SAVEPOINT sp_verif_notif')
        cursor.execute(f'''
            INSERT INTO notifications (user_id, notification_type, title, message, status, data, created_at)
            VALUES ({PH}, {PH}, {PH}, {PH}, 'unread', {PH}, {PH})
        ''', (user_id, notif_type, title, message, json.dumps({'type': notif_type}), now))
        if PH == '%s':
            cursor.execute('RELEASE SAVEPOINT sp_verif_notif')
    except Exception as ne:
        print(f"[Verification Notification Warning] {ne}")
        if PH == '%s':
            try:
                cursor.execute('ROLLBACK TO SAVEPOINT sp_verif_notif')
            except Exception:
                pass


def _ensure_physical_onboarding_table():
    global _physical_onboarding_ensured
    if _physical_onboarding_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            needs_create = True
            if PH == '%s':
                cursor.execute("SELECT to_regclass('physical_onboarding_requests') AS tbl")
                _reg_row = cursor.fetchone()
                needs_create = ((dict_from_row(_reg_row).get('tbl') if (isinstance(_reg_row, dict) or hasattr(_reg_row, 'keys')) else _reg_row[0]) is None) if _reg_row else True
            if needs_create:
                if PH == '%s':
                    cursor.execute('SELECT pg_advisory_xact_lock(8429101)')
                cursor.execute('''
                    CREATE TABLE IF NOT EXISTS physical_onboarding_requests (
                        id SERIAL PRIMARY KEY,
                        user_id VARCHAR(50) NOT NULL,
                        user_name VARCHAR(255) NOT NULL,
                        address TEXT NOT NULL,
                        primary_phone VARCHAR(20) NOT NULL,
                        alternative_phone VARCHAR(20) NOT NULL,
                        skills TEXT NOT NULL,
                        govt_id_type VARCHAR(50),
                        govt_id_number VARCHAR(100),
                        preferred_slot VARCHAR(100),
                        notes TEXT,
                        status VARCHAR(50) NOT NULL DEFAULT 'pending',
                        created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                        updated_at TIMESTAMP
                    )
                ''')
                try:
                    cursor.execute('CREATE INDEX IF NOT EXISTS idx_phy_onboard_user_id ON physical_onboarding_requests(user_id)')
                    cursor.execute('CREATE INDEX IF NOT EXISTS idx_phy_onboard_status ON physical_onboarding_requests(status)')
                except Exception:
                    pass
                conn.commit()
            _ensure_table_columns(cursor, conn, 'users', [
                ('physical_verification_status', "VARCHAR(50) DEFAULT 'none'"),
                ('physical_verification_rejected_at', 'TIMESTAMP'),
                ('physical_verification_reject_reason', 'TEXT'),
            ])
        _physical_onboarding_ensured = True
        print("[Onboarding] ✅ physical_onboarding_requests table & columns verified")
    except Exception as e:
        print(f"[Onboarding] ⚠️ _ensure_physical_onboarding_table error: {e}")


@app.route('/api/helper/physical-verification/request', methods=['POST'])
@require_auth
def request_helper_physical_verification():
    """Helper: Submit physical onboarding verification request to admin for sensitive skills"""
    _ensure_physical_onboarding_table()
    data = request.get_json(silent=True) or {}
    uid = str(request.user_id)

    user_row = get_user_by_id(uid)
    if is_confirmed_underage_user(user_row):
        return jsonify({'success': False, 'message': MIN_AGE_ERROR_MESSAGE}), 403

    name = (data.get('name') or '').strip()
    address = (data.get('address') or '').strip()
    pincode = (data.get('pincode') or '').strip()
    email = (data.get('email') or (user_row.get('email') if user_row else '') or '').strip()
    primary_phone = (data.get('primaryPhone') or '').strip()
    alternative_phone_raw = (data.get('alternativePhone') or '').strip()
    alt_digits = ''.join([c for c in alternative_phone_raw if c.isdigit()])
    alternative_phone = '' if alt_digits in ('9000000000', '9999999999', '') else alternative_phone_raw
    skills = data.get('skills')
    if isinstance(skills, list):
        skills_str = ', '.join([s.strip() for s in skills if s.strip()])
    else:
        skills_str = str(skills or '').strip()
    govt_id_type = (data.get('govtIdType') or 'In-person Verification').strip()
    govt_id_number = (data.get('govtIdNumber') or '').strip()
    preferred_slot = (data.get('preferredSlot') or 'Flexible / In-person').strip()
    notes = (data.get('notes') or '').strip()
    partner_cat = (data.get('partnerCategory') or '').strip().lower()
    partner_sub = (data.get('partnerSubcategory') or '').strip().lower()
    doc_front_image = data.get('docFrontImage')
    doc_back_image = data.get('docBackImage')
    live_photo = data.get('livePhoto')
    aadhaar_num = (data.get('aadhaarNumber') or (govt_id_number if 'aadhaar' in govt_id_type.lower() else '') or '').strip().upper()
    pan_num = (data.get('panNumber') or (govt_id_number if 'pan' in govt_id_type.lower() else '') or '').strip().upper()
    aadhaar_front = data.get('aadhaarFrontImage') or (doc_front_image if 'aadhaar' in govt_id_type.lower() else None)
    aadhaar_back = data.get('aadhaarBackImage') or (doc_back_image if 'aadhaar' in govt_id_type.lower() else None)
    pan_front = data.get('panFrontImage') or (doc_front_image if 'pan' in govt_id_type.lower() else None)

    # Validation
    if not name:
        return jsonify({'success': False, 'message': 'Full Name is required'}), 400
    if not address or len(address) < 8:
        return jsonify({'success': False, 'message': 'Complete residential address is required'}), 400
    clean_pri = ''.join([c for c in primary_phone if c.isdigit()])
    if len(clean_pri) < 10:
        return jsonify({'success': False, 'message': 'Valid 10-digit primary mobile number is required'}), 400
    if alternative_phone:
        clean_alt = ''.join([c for c in alternative_phone if c.isdigit()])
        if len(clean_alt) < 10:
            return jsonify({'success': False, 'message': 'Valid 10-digit alternative mobile number is required if provided'}), 400
        if clean_alt == clean_pri:
            return jsonify({'success': False, 'message': 'Alternative mobile number must be different from primary mobile number'}), 400
    if not skills_str:
        return jsonify({'success': False, 'message': 'At least one sensitive skill must be selected'}), 400
    if 'voter' in govt_id_type.lower():
        return jsonify({'success': False, 'message': 'Voter ID is not accepted. Submit Aadhaar Card and PAN Card.'}), 400
    if aadhaar_num:
        ok_a, aadhaar_num, err_a = _validate_gov_id_format('aadhaar', aadhaar_num)
        if not ok_a:
            return jsonify({'success': False, 'message': err_a}), 400
    if pan_num:
        ok_p, pan_num, err_p = _validate_gov_id_format('pan', pan_num)
        if not ok_p:
            return jsonify({'success': False, 'message': err_p}), 400
    if govt_id_number:
        fmt_ok, govt_id_number, fmt_err = _validate_gov_id_format(govt_id_type, govt_id_number)
        if not fmt_ok:
            return jsonify({'success': False, 'message': fmt_err}), 400
    if not govt_id_number and aadhaar_num:
        govt_id_type = 'Aadhaar + PAN' if pan_num else 'Aadhaar Card'
        govt_id_number = f'{aadhaar_num} / {pan_num}' if pan_num else aadhaar_num
    doc_front_image = doc_front_image or aadhaar_front or pan_front
    doc_back_image = doc_back_image or aadhaar_back

    scan_res = {'ocrStatus': 'no_image', 'detectedType': None, 'detectedNumber': None, 'note': ''}
    if aadhaar_front and aadhaar_num:
        s_a = _scan_and_verify_document_image(aadhaar_front, 'aadhaar', aadhaar_num)
        if not s_a['ok']:
            return jsonify({'success': False, 'message': s_a['note'], 'ocrStatus': s_a['ocrStatus']}), 400
        scan_res = s_a
    if pan_front and pan_num:
        s_p = _scan_and_verify_document_image(pan_front, 'pan', pan_num)
        if not s_p['ok']:
            return jsonify({'success': False, 'message': s_p['note'], 'ocrStatus': s_p['ocrStatus']}), 400
        if scan_res['ocrStatus'] == 'no_image':
            scan_res = s_p
    elif doc_front_image and not (aadhaar_front and aadhaar_num):
        scan_res = _scan_and_verify_document_image(doc_front_image, govt_id_type, govt_id_number)
        if not scan_res['ok']:
            return jsonify({'success': False, 'message': scan_res['note'], 'ocrStatus': scan_res['ocrStatus']}), 400

    # 24-hour rejection cooldown check
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT status, updated_at, notes
                FROM physical_onboarding_requests
                WHERE user_id = {PH}
                ORDER BY id DESC LIMIT 1
            ''', (uid,))
            last_req = cursor.fetchone()
            if last_req:
                lr = dict_from_row(last_req)
                if lr.get('status') == 'rejected' and lr.get('updated_at'):
                    rej_at = lr['updated_at']
                    if isinstance(rej_at, str):
                        try:
                            rej_at = datetime.datetime.fromisoformat(rej_at.replace('Z', '+00:00'))
                        except Exception:
                            rej_at = None
                    if rej_at:
                        now_val = datetime.datetime.now(rej_at.tzinfo) if rej_at.tzinfo else datetime.datetime.now()
                        diff = (rej_at + datetime.timedelta(hours=24)) - now_val
                        if diff.total_seconds() > 0:
                            rem_secs = int(diff.total_seconds())
                            hrs = rem_secs // 3600
                            mins = (rem_secs % 3600) // 60
                            rem_str = f"{hrs}h {mins}m" if hrs > 0 else f"{mins}m"
                            reason_text = lr.get('notes') or 'Onboarding criteria not met'
                            return jsonify({
                                'success': False,
                                'message': f'Your previous onboarding request was rejected ({reason_text}). You can reapply after 24 hours. Remaining time: {rem_str}.',
                                'cooldownActive': True,
                                'remainingSeconds': rem_secs,
                                'rejectionReason': reason_text,
                                'rejectedAt': rej_at.isoformat()
                            }), 400
    except Exception as ce:
        print(f"[Physical Onboarding Cooldown Check Warning] {ce}")

    now = datetime.datetime.now()
    try:
        with get_db() as (cursor, conn):
            for col_sql in [
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS pincode VARCHAR(20)",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS email VARCHAR(255)",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS doc_front_image TEXT",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS doc_back_image TEXT",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS live_photo TEXT",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS partner_category VARCHAR(30)",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS ocr_status VARCHAR(40)",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS ocr_detected_type VARCHAR(40)",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS ocr_detected_number VARCHAR(100)",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS ocr_flag_reason TEXT",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS aadhaar_number VARCHAR(20)",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS aadhaar_front_image TEXT",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS aadhaar_back_image TEXT",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS pan_number VARCHAR(20)",
                "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS pan_front_image TEXT",
                "ALTER TABLE physical_onboarding_requests ALTER COLUMN alternative_phone DROP NOT NULL",
            ]:
                try:
                    cursor.execute(col_sql)
                except Exception:
                    pass
            ok_dup, dup_msg = _check_identity_duplicates(
                cursor,
                uid,
                phone=primary_phone,
                aadhaar_number=aadhaar_num,
                pan_number=pan_num,
                app_type='partner',
                target_category=(partner_cat or 'home'),
            )
            if not ok_dup:
                return jsonify({'success': False, 'message': dup_msg}), 409
            # Prevent duplicate pending physical onboarding rows for the same user & category
            cursor.execute(f'''
                SELECT id FROM physical_onboarding_requests
                WHERE CAST(user_id AS VARCHAR) = {PH}
                  AND LOWER(COALESCE(partner_category, '')) = LOWER(COALESCE({PH}, ''))
                  AND LOWER(COALESCE(status, 'pending')) = 'pending'
                ORDER BY id DESC
                LIMIT 1
            ''', (uid, partner_cat or ''))
            existing_pending = cursor.fetchone()
            if existing_pending:
                existing_id = (dict_from_row(existing_pending).get('id') if (isinstance(existing_pending, dict) or hasattr(existing_pending, 'keys')) else existing_pending[0])
                cursor.execute(f'''
                    UPDATE physical_onboarding_requests
                    SET user_name = {PH}, address = {PH}, primary_phone = {PH}, alternative_phone = {PH},
                        skills = {PH}, govt_id_type = {PH}, govt_id_number = {PH}, preferred_slot = {PH}, notes = {PH},
                        pincode = {PH}, email = {PH}, doc_front_image = {PH}, doc_back_image = {PH}, live_photo = {PH},
                        aadhaar_number = {PH}, aadhaar_front_image = {PH}, aadhaar_back_image = {PH},
                        pan_number = {PH}, pan_front_image = {PH},
                        ocr_status = {PH}, ocr_detected_type = {PH}, ocr_detected_number = {PH}, ocr_flag_reason = {PH},
                        updated_at = {PH}
                    WHERE id = {PH}
                    RETURNING id
                ''', (name, address, primary_phone, (alternative_phone or None), skills_str, govt_id_type, govt_id_number, preferred_slot, notes,
                      pincode or None, email or None, doc_front_image, doc_back_image, live_photo,
                      aadhaar_num or None, aadhaar_front, aadhaar_back, pan_num or None, pan_front,
                      scan_res.get('ocrStatus'), scan_res.get('detectedType'), scan_res.get('detectedNumber'), scan_res.get('note'), now, existing_id))
            else:
                cursor.execute(f'''
                    INSERT INTO physical_onboarding_requests
                    (user_id, user_name, address, primary_phone, alternative_phone, skills, govt_id_type, govt_id_number, preferred_slot, notes,
                     pincode, email, doc_front_image, doc_back_image, live_photo, partner_category,
                     aadhaar_number, aadhaar_front_image, aadhaar_back_image, pan_number, pan_front_image,
                     ocr_status, ocr_detected_type, ocr_detected_number, ocr_flag_reason, status, created_at)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                            {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                            {PH}, {PH}, {PH}, {PH}, {PH},
                            {PH}, {PH}, {PH}, {PH}, 'pending', {PH})
                    RETURNING id
                ''', (uid, name, address, primary_phone, (alternative_phone or None), skills_str, govt_id_type, govt_id_number, preferred_slot, notes,
                      pincode or None, email or None, doc_front_image, doc_back_image, live_photo, partner_cat or None,
                      aadhaar_num or None, aadhaar_front, aadhaar_back, pan_num or None, pan_front,
                      scan_res.get('ocrStatus'), scan_res.get('detectedType'), scan_res.get('detectedNumber'), scan_res.get('note'), now))
            row = cursor.fetchone()
            req_id = (dict_from_row(row).get('id') if (isinstance(row, dict) or hasattr(row, 'keys')) else row[0]) if row else None

            # Update user profile verification status & consented partner onboarding fields
            doc_type_norm = 'aadhaar' if ('aadhaar' in govt_id_type.lower() or aadhaar_num) else 'pan'
            cursor.execute(f'''
                UPDATE users
                SET physical_verification_status = 'pending',
                    partner_onboarding_status = 'pending',
                    partner_onboarding_submitted_at = {PH},
                    partner_onboarding_notes = NULL,
                    partner_category = COALESCE(NULLIF({PH}, ''), partner_category),
                    partner_subcategory = COALESCE(NULLIF({PH}, ''), partner_subcategory),
                    partner_address = COALESCE(NULLIF({PH}, ''), partner_address),
                    partner_pincode = COALESCE(NULLIF({PH}, ''), partner_pincode),
                    partner_live_photo = COALESCE({PH}, partner_live_photo),
                    aadhaar_number = COALESCE(NULLIF({PH}, ''), aadhaar_number),
                    aadhaar_front_image = COALESCE({PH}, aadhaar_front_image),
                    aadhaar_back_image = COALESCE({PH}, aadhaar_back_image),
                    pan_number = COALESCE(NULLIF({PH}, ''), pan_number),
                    pan_front_image = COALESCE({PH}, pan_front_image),
                    kyc_document_type = COALESCE(NULLIF(kyc_document_type, ''), {PH}),
                    kyc_document_number = COALESCE(NULLIF(kyc_document_number, ''), {PH}),
                    kyc_document_image = COALESCE({PH}, kyc_document_image),
                    kyc_document_image_back = COALESCE({PH}, kyc_document_image_back),
                    kyc_live_selfie = COALESCE({PH}, kyc_live_selfie),
                    kyc_status = CASE WHEN kyc_status IN ('approved', 'verified') THEN kyc_status ELSE 'pending' END
                WHERE id = {PH}
            ''', (now, partner_cat, partner_sub, address, pincode, live_photo,
                  aadhaar_num, aadhaar_front, aadhaar_back, pan_num, pan_front,
                  doc_type_norm, (aadhaar_num or govt_id_number), (aadhaar_front or doc_front_image), (aadhaar_back or doc_back_image), live_photo, uid))

            # Confirmation notification to helper (savepoint-protected, valid FK)
            _safe_insert_verification_notif(
                cursor,
                uid,
                'physical_onboarding_received',
                'Physical Verification Request Received',
                f'Your physical onboarding request for skills ({skills_str}) has been received. Verification review completes within 24 hours.',
                now,
            )

            conn.commit()

        return jsonify({
            'success': True,
            'message': 'Onboarding verification request submitted! Verification review completes within 24 hours.',
            'requestId': req_id,
            'status': 'pending'
        })
    except Exception as e:
        print(f"[Helper Physical Verification Error] {e}")
        return jsonify({'success': False, 'message': 'Failed to submit physical onboarding request. Please try again.'}), 500


@app.route('/api/helper/physical-verification/status', methods=['GET'])
@require_auth
def get_helper_physical_verification_status():
    """Helper: Get latest physical verification request status"""
    _ensure_physical_onboarding_table()
    uid = str(request.user_id)
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT id, user_name, address, primary_phone, alternative_phone, skills,
                       govt_id_type, govt_id_number, preferred_slot, notes, status, created_at, updated_at
                FROM physical_onboarding_requests
                WHERE user_id = {PH}
                ORDER BY created_at DESC LIMIT 1
            ''', (uid,))
            row = cursor.fetchone()

        if not row:
            return jsonify({
                'success': True,
                'status': 'none',
                'hasRequest': False
            })

        r = dict_from_row(row)
        can_reapply = True
        remaining_seconds = 0
        rej_at = r.get('updated_at')
        if r.get('status') == 'rejected' and rej_at:
            if isinstance(rej_at, str):
                try:
                    rej_at = datetime.datetime.fromisoformat(rej_at.replace('Z', '+00:00'))
                except Exception:
                    rej_at = None
            if rej_at:
                now_val = datetime.datetime.now(rej_at.tzinfo) if rej_at.tzinfo else datetime.datetime.now()
                diff = (rej_at + datetime.timedelta(hours=24)) - now_val
                if diff.total_seconds() > 0:
                    can_reapply = False
                    remaining_seconds = int(diff.total_seconds())

        return jsonify({
            'success': True,
            'hasRequest': True,
            'request': {
                'id': r.get('id'),
                'userName': r.get('user_name'),
                'address': r.get('address'),
                'primaryPhone': r.get('primary_phone'),
                'alternativePhone': r.get('alternative_phone'),
                'skills': r.get('skills'),
                'govtIdType': r.get('govt_id_type'),
                'govtIdNumber': r.get('govt_id_number'),
                'preferredSlot': r.get('preferred_slot'),
                'notes': r.get('notes'),
                'status': r.get('status', 'pending'),
                'createdAt': r.get('created_at').isoformat() if hasattr(r.get('created_at'), 'isoformat') else str(r.get('created_at') or ''),
                'updatedAt': r.get('updated_at').isoformat() if hasattr(r.get('updated_at'), 'isoformat') else str(r.get('updated_at') or ''),
                'rejectedAt': (r.get('updated_at').isoformat() if hasattr(r.get('updated_at'), 'isoformat') else str(r.get('updated_at') or '')) if r.get('status') == 'rejected' else None,
                'rejectionReason': r.get('notes') if r.get('status') == 'rejected' else None,
                'canReapply': can_reapply,
                'remainingSeconds': remaining_seconds,
            }
        })
    except Exception as e:
        print(f"[Helper Physical Verification Status Error] {e}")
        return jsonify({'success': False, 'message': 'Failed to fetch status'}), 500


@app.route('/api/admin/physical-verification/pending', methods=['GET'])
@require_admin
def admin_list_pending_physical_verifications():
    """Admin: List pending physical verification requests"""
    _ensure_physical_onboarding_table()
    try:
        with get_db() as (cursor, conn):
            cursor.execute('''
                SELECT id, user_id, user_name, address, primary_phone, alternative_phone,
                       skills, govt_id_type, govt_id_number, preferred_slot, notes, status, created_at
                FROM physical_onboarding_requests
                WHERE status = 'pending'
                ORDER BY created_at DESC
            ''')
            rows = cursor.fetchall()
            items = []
            for row in rows:
                r = dict_from_row(row)
                items.append({
                    'id': r.get('id'),
                    'userId': r.get('user_id'),
                    'userName': r.get('user_name'),
                    'address': r.get('address'),
                    'primaryPhone': r.get('primary_phone'),
                    'alternativePhone': r.get('alternative_phone'),
                    'skills': r.get('skills'),
                    'govtIdType': r.get('govt_id_type'),
                    'govtIdNumber': r.get('govt_id_number'),
                    'preferredSlot': r.get('preferred_slot'),
                    'notes': r.get('notes'),
                    'status': r.get('status'),
                    'createdAt': str(r.get('created_at'))
                })
        return jsonify({'success': True, 'requests': items})
    except Exception as e:
        print(f"[ADMIN PHYSICAL VERIFICATION LIST] {e}")
        return jsonify({'success': False, 'message': 'Failed to load requests'}), 500


@app.route('/api/admin/physical-verification/<int:request_id>/approve', methods=['POST'])
@app.route('/api/admin/physical-verification/approve', methods=['POST'])
@require_admin
def admin_approve_physical_verification(request_id=None):
    """Admin: Approve physical onboarding verification and automatically save sensitive skills to helper profile"""
    _ensure_physical_onboarding_table()
    data = request.get_json(silent=True) or {}
    req_id = request_id or data.get('requestId') or data.get('request_id') or data.get('id')
    if not req_id:
        return jsonify({'success': False, 'message': 'Request ID is required'}), 400

    now = datetime.datetime.now()
    import json as _json_pv
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT id, user_id, user_name, skills, status
                FROM physical_onboarding_requests
                WHERE id = {PH}
            ''', (req_id,))
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'Verification request not found'}), 404

            req = dict_from_row(row)
            user_id = str(req.get('user_id'))
            user_name = str(req.get('user_name') or 'Helper')
            skills_str = str(req.get('skills') or '').strip()

            # 1. Update physical onboarding request status
            cursor.execute(f'''
                UPDATE physical_onboarding_requests
                SET status = 'verified', updated_at = {PH}
                WHERE id = {PH}
            ''', (now, req_id))

            # 2. Automatically save approved skills to helper's profile
            cursor.execute(f'''
                SELECT id, skills, physical_verification_status
                FROM users
                WHERE id = {PH}
            ''', (user_id,))
            u_row = cursor.fetchone()
            if u_row:
                user_dict = dict_from_row(u_row)
                current_skills = []
                raw_skills = user_dict.get('skills')
                if raw_skills:
                    try:
                        current_skills = _json_pv.loads(raw_skills) if isinstance(raw_skills, str) else list(raw_skills)
                    except Exception:
                        current_skills = [s.strip() for s in str(raw_skills).split(',') if s.strip()]

                # Parse approved sensitive skills from request
                approved_skills = [s.strip() for s in skills_str.split(',') if s.strip()]
                merged_skills = list(current_skills)
                existing_lower = {s.lower() for s in merged_skills}
                for s in approved_skills:
                    if s.lower() not in existing_lower:
                        merged_skills.append(s)
                        existing_lower.add(s.lower())

                cursor.execute(f'''
                    UPDATE users
                    SET skills = {PH},
                        physical_verification_status = 'verified',
                        partner_onboarding_status = 'verified',
                        partner_onboarding_notes = NULL,
                        partner_category = COALESCE(NULLIF(partner_category, ''), 'home'),
                        kyc_status = CASE WHEN LOWER(COALESCE(kyc_status, 'none')) IN ('approved', 'verified') THEN kyc_status ELSE 'verified' END
                    WHERE id = {PH}
                ''', (_json_pv.dumps(merged_skills), user_id))
                _ensure_role_profile(user_id, 'partner', user_name)

            # 3. Send notification to helper (savepoint-protected)
            notif_title = 'Skills Verification Approved! 🛡️'
            notif_body = (
                f'Congratulations {user_name}! Your onboarding verification has been approved by Admin. '
                f'Your sensitive skills ({skills_str}) are now automatically activated on your profile.'
            )
            _safe_insert_verification_notif(
                cursor,
                user_id,
                'physical_onboarding_approved',
                notif_title,
                notif_body,
                now,
            )

            conn.commit()

        _run_async_bg(
            send_fcm_to_user,
            user_id,
            notif_title,
            notif_body,
            {'type': 'physical_onboarding_approved', 'status': 'verified'},
            app_type='partner',
        )

        return jsonify({
            'success': True,
            'message': f'Onboarding request approved and skills ({skills_str}) successfully activated on helper profile.',
            'requestId': req_id,
            'userId': user_id,
            'status': 'verified'
        })
    except Exception as e:
        print(f"[ADMIN APPROVE PHYSICAL VERIFICATION ERROR] {e}")
        return jsonify({'success': False, 'message': 'Failed to approve verification request'}), 500


@app.route('/api/admin/physical-verification/<int:request_id>/reject', methods=['POST'])
@app.route('/api/admin/physical-verification/reject', methods=['POST'])
@require_admin
def admin_reject_physical_verification(request_id=None):
    """Admin: Reject physical onboarding verification request"""
    _ensure_physical_onboarding_table()
    data = request.get_json(silent=True) or {}
    req_id = request_id or data.get('requestId') or data.get('request_id') or data.get('id')
    reason = (data.get('reason') or 'Verification criteria not met. Please contact support.').strip()
    if not req_id:
        return jsonify({'success': False, 'message': 'Request ID is required'}), 400

    now = datetime.datetime.now()
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT id, user_id, user_name, skills, status
                FROM physical_onboarding_requests
                WHERE id = {PH}
            ''', (req_id,))
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'Verification request not found'}), 404

            req = dict_from_row(row)
            user_id = str(req.get('user_id'))

            cursor.execute(f'''
                UPDATE physical_onboarding_requests
                SET status = 'rejected', notes = {PH}, updated_at = {PH}
                WHERE id = {PH}
            ''', (reason, now, req_id))

            cursor.execute(f'''
                UPDATE users
                SET physical_verification_status = 'rejected',
                    physical_verification_rejected_at = {PH},
                    physical_verification_reject_reason = {PH}
                WHERE id = {PH}
            ''', (now, reason, user_id))

            notif_title = 'Onboarding Verification Rejected 🛡️'
            notif_body = (
                f'Your onboarding request for sensitive skills was not approved: {reason}. '
                'You can reapply with updated details after 24 hours.'
            )
            _safe_insert_verification_notif(
                cursor,
                user_id,
                'physical_onboarding_rejected',
                notif_title,
                notif_body,
                now,
            )

            conn.commit()

        _run_async_bg(
            send_fcm_to_user,
            user_id,
            notif_title,
            notif_body,
            {'type': 'physical_onboarding_rejected', 'status': 'rejected'},
        )

        return jsonify({
            'success': True,
            'message': 'Onboarding request rejected.',
            'requestId': req_id,
            'status': 'rejected'
        })
    except Exception as e:
        print(f"[ADMIN REJECT PHYSICAL VERIFICATION ERROR] {e}")
        return jsonify({'success': False, 'message': 'Failed to reject verification request'}), 500



# ========================================
# HELPER VEHICLE VERIFICATION & ONBOARDING
# ========================================

_vehicle_verification_ensured = False

def _ensure_vehicle_verification_table():
    global _vehicle_verification_ensured
    if _vehicle_verification_ensured:
        return
    try:
        with get_db() as (cursor, conn):
            needs_create = True
            if PH == '%s':
                cursor.execute("SELECT to_regclass('vehicle_verification_requests') AS tbl")
                _reg_row = cursor.fetchone()
                needs_create = ((dict_from_row(_reg_row).get('tbl') if (isinstance(_reg_row, dict) or hasattr(_reg_row, 'keys')) else _reg_row[0]) is None) if _reg_row else True
            if needs_create:
                if PH == '%s':
                    cursor.execute('SELECT pg_advisory_xact_lock(8429102)')
                cursor.execute('''
                    CREATE TABLE IF NOT EXISTS vehicle_verification_requests (
                        id SERIAL PRIMARY KEY,
                        user_id VARCHAR(50) NOT NULL,
                        user_name VARCHAR(255) NOT NULL,
                        address TEXT NOT NULL,
                        primary_phone VARCHAR(20) NOT NULL,
                        alternative_phone VARCHAR(20) NOT NULL,
                        skills TEXT NOT NULL,
                        dl_number VARCHAR(100) NOT NULL,
                        dl_image TEXT,
                        rc_number VARCHAR(100) NOT NULL,
                        rc_image TEXT,
                        vehicle_type VARCHAR(100),
                        notes TEXT,
                        status VARCHAR(50) NOT NULL DEFAULT 'pending',
                        created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                        updated_at TIMESTAMP
                    )
                ''')
                try:
                    cursor.execute('CREATE INDEX IF NOT EXISTS idx_veh_verif_user_id ON vehicle_verification_requests(user_id)')
                    cursor.execute('CREATE INDEX IF NOT EXISTS idx_veh_verif_status ON vehicle_verification_requests(status)')
                except Exception:
                    pass
                conn.commit()
            _ensure_table_columns(cursor, conn, 'users', [
                ('vehicle_verification_status', "VARCHAR(50) DEFAULT 'none'"),
                ('vehicle_verification_rejected_at', 'TIMESTAMP'),
                ('vehicle_verification_reject_reason', 'TEXT'),
            ])
        _vehicle_verification_ensured = True
        print("[Vehicle Verification] ✅ vehicle_verification_requests table & columns verified")
    except Exception as e:
        print(f"[Vehicle Verification] ⚠️ _ensure_vehicle_verification_table error: {e}")


@app.route('/api/helper/vehicle-verification/request', methods=['POST'])
@require_auth
def request_helper_vehicle_verification():
    """Helper: Submit vehicle verification request (DL & RC) to admin for vehicle skills"""
    _ensure_vehicle_verification_table()
    import base64 as _b64
    uid = str(request.user_id)
    now = datetime.datetime.now(datetime.timezone.utc)

    def _file_to_data_uri(field_name):
        f = request.files.get(field_name)
        if not f:
            return None, None, 0
        raw = f.read()
        size = len(raw)
        mime = (f.content_type or '').split(';')[0].strip().lower()
        if not mime or mime == 'application/octet-stream':
            fname = (f.filename or '').lower()
            mime = 'image/png' if fname.endswith('.png') else 'image/jpeg'
        return f'data:{mime};base64,{_b64.b64encode(raw).decode()}', mime, size

    content_type = request.content_type or ''
    if 'multipart/form-data' in content_type:
        name = (request.form.get('name') or '').strip()
        address = (request.form.get('address') or '').strip()
        primary_phone = (request.form.get('primaryPhone') or '').strip()
        alternative_phone = (request.form.get('alternativePhone') or '').strip()
        skills = request.form.get('skills') or ''
        dl_number = (request.form.get('dlNumber') or '').strip().upper()
        rc_number = (request.form.get('rcNumber') or '').strip().upper()
        vehicle_type = (request.form.get('vehicleType') or 'Two Wheeler').strip()
        notes = (request.form.get('notes') or '').strip()

        dl_data_uri, dl_mime, dl_size = _file_to_data_uri('dlImage')
        rc_data_uri, rc_mime, rc_size = _file_to_data_uri('rcImage')
    else:
        data = request.get_json(silent=True) or {}
        name = (data.get('name') or '').strip()
        address = (data.get('address') or '').strip()
        primary_phone = (data.get('primaryPhone') or '').strip()
        alternative_phone = (data.get('alternativePhone') or '').strip()
        skills = data.get('skills') or ''
        dl_number = (data.get('dlNumber') or '').strip().upper()
        rc_number = (data.get('rcNumber') or '').strip().upper()
        vehicle_type = (data.get('vehicleType') or 'Two Wheeler').strip()
        notes = (data.get('notes') or '').strip()

        dl_data_uri = data.get('dlImage')
        rc_data_uri = data.get('rcImage')
        dl_mime = 'image/jpeg'
        rc_mime = 'image/jpeg'
        dl_size = len(dl_data_uri or '')
        rc_size = len(rc_data_uri or '')

    if isinstance(skills, list):
        skills_str = ', '.join([s.strip() for s in skills if s.strip()])
    else:
        skills_str = str(skills).strip()

    # Validations
    if not name:
        return jsonify({'success': False, 'message': 'Full Legal Name is required'}), 400
    if not address or len(address) < 8:
        return jsonify({'success': False, 'message': 'Complete residential address is required'}), 400
    clean_pri = ''.join([c for c in primary_phone if c.isdigit()])
    if len(clean_pri) < 10:
        return jsonify({'success': False, 'message': 'Valid 10-digit primary mobile number is required'}), 400
    if alternative_phone:
        clean_alt = ''.join([c for c in alternative_phone if c.isdigit()])
        if len(clean_alt) < 10:
            return jsonify({'success': False, 'message': 'Valid 10-digit alternative mobile number is required if provided'}), 400
        if clean_alt == clean_pri:
            return jsonify({'success': False, 'message': 'Alternative mobile number must be different from primary mobile number'}), 400
    if not dl_number:
        return jsonify({'success': False, 'message': 'Driving License number is required'}), 400
    if not rc_number:
        return jsonify({'success': False, 'message': 'Vehical RC number is required'}), 400
    if not dl_data_uri:
        return jsonify({'success': False, 'message': 'Driving License photo is required'}), 400
    if not rc_data_uri:
        return jsonify({'success': False, 'message': 'Vehical RC photo is required'}), 400

    # Max 2MB check: 2 * 1024 * 1024 bytes
    MAX_SIZE = 2 * 1024 * 1024
    if dl_size > MAX_SIZE:
        return jsonify({'success': False, 'message': 'Driving License image exceeds 2MB limit'}), 400
    if rc_size > MAX_SIZE:
        return jsonify({'success': False, 'message': 'Vehical RC image exceeds 2MB limit'}), 400

    # PNG/JPEG format check
    if dl_mime and not any(m in dl_mime for m in ('jpeg', 'jpg', 'png')):
        return jsonify({'success': False, 'message': 'Driving License must be in PNG or JPEG format'}), 400
    if rc_mime and not any(m in rc_mime for m in ('jpeg', 'jpg', 'png')):
        return jsonify({'success': False, 'message': 'Vehical RC must be in PNG or JPEG format'}), 400

    # 24-hour rejection cooldown check
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT status, updated_at, notes
                FROM vehicle_verification_requests
                WHERE user_id = {PH}
                ORDER BY id DESC LIMIT 1
            ''', (uid,))
            last_req = cursor.fetchone()
            if last_req:
                lr = dict_from_row(last_req)
                if lr.get('status') == 'rejected' and lr.get('updated_at'):
                    rej_at = lr['updated_at']
                    if isinstance(rej_at, str):
                        try:
                            rej_at = datetime.datetime.fromisoformat(rej_at.replace('Z', '+00:00'))
                        except Exception:
                            rej_at = None
                    if rej_at:
                        now_val = datetime.datetime.now(rej_at.tzinfo) if rej_at.tzinfo else datetime.datetime.now()
                        diff = (rej_at + datetime.timedelta(hours=24)) - now_val
                        if diff.total_seconds() > 0:
                            rem_secs = int(diff.total_seconds())
                            hrs = rem_secs // 3600
                            mins = (rem_secs % 3600) // 60
                            rem_str = f"{hrs}h {mins}m" if hrs > 0 else f"{mins}m"
                            reason_text = lr.get('notes') or 'Documents could not be validated'
                            return jsonify({
                                'success': False,
                                'message': f'Your previous vehicle verification request was rejected ({reason_text}). You can reapply after 24 hours. Remaining time: {rem_str}.',
                                'cooldownActive': True,
                                'remainingSeconds': rem_secs,
                                'rejectionReason': reason_text,
                                'rejectedAt': rej_at.isoformat()
                            }), 400
    except Exception as ce:
        print(f"[Vehicle Verification Cooldown Check Warning] {ce}")

    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                INSERT INTO vehicle_verification_requests
                (user_id, user_name, address, primary_phone, alternative_phone, skills, dl_number, dl_image, rc_number, rc_image, vehicle_type, notes, status, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, 'pending', {PH})
                RETURNING id
            ''', (uid, name, address, primary_phone, alternative_phone, skills_str, dl_number, dl_data_uri, rc_number, rc_data_uri, vehicle_type, notes, now))
            row = cursor.fetchone()
            req_id = (dict_from_row(row).get('id') if (isinstance(row, dict) or hasattr(row, 'keys')) else row[0]) if row else None

            cursor.execute(f'''
                UPDATE users SET vehicle_verification_status = 'pending' WHERE id = {PH}
            ''', (uid,))

            # Confirmation notification to helper (savepoint-protected, valid FK)
            _safe_insert_verification_notif(
                cursor,
                uid,
                'vehicle_verification_received',
                'Vehicle Verification Request Received',
                f'Your vehicle verification request (DL: {dl_number}, RC: {rc_number}) for skills ({skills_str}) has been received. Verification review completes within 24 hours.',
                now,
            )

            conn.commit()

        return jsonify({
            'success': True,
            'message': 'Vehicle verification request submitted! Verification review completes within 24 hours.',
            'requestId': req_id,
            'status': 'pending'
        })
    except Exception as e:
        import traceback
        traceback.print_exc()
        print(f"[Helper Vehicle Verification Error] {e}")
        return jsonify({'success': False, 'message': 'Failed to submit vehicle verification request. Please try again.'}), 500


@app.route('/api/helper/vehicle-verification/status', methods=['GET'])
@require_auth
def get_helper_vehicle_verification_status():
    """Helper: Get latest vehicle verification request status"""
    _ensure_vehicle_verification_table()
    uid = str(request.user_id)
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT id, user_name, address, primary_phone, alternative_phone, skills,
                       dl_number, rc_number, vehicle_type, notes, status, created_at, updated_at
                FROM vehicle_verification_requests
                WHERE user_id = {PH}
                ORDER BY created_at DESC LIMIT 1
            ''', (uid,))
            row = cursor.fetchone()

        if not row:
            return jsonify({
                'success': True,
                'status': 'none',
                'hasRequest': False
            })

        r = dict_from_row(row)
        can_reapply = True
        remaining_seconds = 0
        rej_at = r.get('updated_at')
        if r.get('status') == 'rejected' and rej_at:
            if isinstance(rej_at, str):
                try:
                    rej_at = datetime.datetime.fromisoformat(rej_at.replace('Z', '+00:00'))
                except Exception:
                    rej_at = None
            if rej_at:
                now_val = datetime.datetime.now(rej_at.tzinfo) if rej_at.tzinfo else datetime.datetime.now()
                diff = (rej_at + datetime.timedelta(hours=24)) - now_val
                if diff.total_seconds() > 0:
                    can_reapply = False
                    remaining_seconds = int(diff.total_seconds())

        return jsonify({
            'success': True,
            'hasRequest': True,
            'request': {
                'id': r.get('id'),
                'userName': r.get('user_name'),
                'address': r.get('address'),
                'primaryPhone': r.get('primary_phone'),
                'alternativePhone': r.get('alternative_phone'),
                'skills': r.get('skills'),
                'dlNumber': r.get('dl_number'),
                'rcNumber': r.get('rc_number'),
                'vehicleType': r.get('vehicle_type'),
                'notes': r.get('notes'),
                'status': r.get('status', 'pending'),
                'createdAt': r.get('created_at').isoformat() if hasattr(r.get('created_at'), 'isoformat') else str(r.get('created_at') or ''),
                'updatedAt': r.get('updated_at').isoformat() if hasattr(r.get('updated_at'), 'isoformat') else str(r.get('updated_at') or ''),
                'rejectedAt': (r.get('updated_at').isoformat() if hasattr(r.get('updated_at'), 'isoformat') else str(r.get('updated_at') or '')) if r.get('status') == 'rejected' else None,
                'rejectionReason': r.get('notes') if r.get('status') == 'rejected' else None,
                'canReapply': can_reapply,
                'remainingSeconds': remaining_seconds,
            }
        })
    except Exception as e:
        print(f"[Helper Vehicle Verification Status Error] {e}")
        return jsonify({'success': False, 'message': 'Failed to fetch status'}), 500


@app.route('/api/admin/vehicle-verification/<int:request_id>/approve', methods=['POST'])
@app.route('/api/admin/vehicle-verification/approve', methods=['POST'])
@require_admin
def admin_approve_vehicle_verification(request_id=None):
    """Admin: Approve vehicle verification and automatically save vehicle skills to helper profile"""
    _ensure_vehicle_verification_table()
    data = request.get_json(silent=True) or {}
    req_id = request_id or data.get('requestId') or data.get('request_id') or data.get('id')
    if not req_id:
        return jsonify({'success': False, 'message': 'Request ID is required'}), 400

    now = datetime.datetime.now()
    import json as _json_vv
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT id, user_id, user_name, skills, dl_number, rc_number, status
                FROM vehicle_verification_requests
                WHERE id = {PH}
            ''', (req_id,))
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'Verification request not found'}), 404

            req = dict_from_row(row)
            user_id = str(req.get('user_id'))
            user_name = str(req.get('user_name') or 'Helper')
            skills_str = str(req.get('skills') or '').strip()

            cursor.execute(f'''
                UPDATE vehicle_verification_requests
                SET status = 'verified', updated_at = {PH}
                WHERE id = {PH}
            ''', (now, req_id))

            cursor.execute(f'''
                SELECT id, skills, vehicle_verification_status
                FROM users
                WHERE id = {PH}
            ''', (user_id,))
            u_row = cursor.fetchone()
            if u_row:
                user_dict = dict_from_row(u_row)
                current_skills = []
                raw_skills = user_dict.get('skills')
                if raw_skills:
                    try:
                        current_skills = _json_vv.loads(raw_skills) if isinstance(raw_skills, str) else list(raw_skills)
                    except Exception:
                        current_skills = [s.strip() for s in str(raw_skills).split(',') if s.strip()]

                approved_skills = [s.strip() for s in skills_str.split(',') if s.strip()]
                merged_skills = list(current_skills)
                existing_lower = {s.lower() for s in merged_skills}
                for s in approved_skills:
                    if s.lower() not in existing_lower:
                        merged_skills.append(s)
                        existing_lower.add(s.lower())

                cursor.execute(f'''
                    UPDATE users
                    SET skills = {PH},
                        vehicle_verification_status = 'verified',
                        partner_onboarding_status = 'verified',
                        partner_category = COALESCE(NULLIF(partner_category, ''), 'delivery'),
                        kyc_status = CASE WHEN LOWER(COALESCE(kyc_status, 'none')) IN ('approved', 'verified') THEN kyc_status ELSE 'verified' END
                    WHERE id = {PH}
                ''', (_json_vv.dumps(merged_skills), user_id))
                try:
                    cursor.execute(
                        f"UPDATE partner_vehicles SET status = 'verified', verified_at = {PH}, updated_at = {PH} WHERE CAST(partner_id AS VARCHAR) = {PH} AND status = 'pending'",
                        (now, now, user_id),
                    )
                except Exception:
                    pass

            notif_title = 'Vehicle Verification Approved! 🚗'
            notif_body = (
                f'Congratulations {user_name}! Your vehicle verification has been approved by Admin. '
                f'Your vehicle skills ({skills_str}) are now active on your profile.'
            )
            _safe_insert_verification_notif(
                cursor,
                user_id,
                'vehicle_verification_approved',
                notif_title,
                notif_body,
                now,
            )

            conn.commit()

        _run_async_bg(
            send_fcm_to_user,
            user_id,
            notif_title,
            notif_body,
            {'type': 'vehicle_verification_approved', 'status': 'verified'},
            app_type='partner',
        )

        return jsonify({'success': True, 'message': 'Vehical verification request approved successfully.'})
    except Exception as e:
        print(f"[ADMIN VEHICLE VERIFICATION APPROVE ERROR] {e}")
        return jsonify({'success': False, 'message': 'Failed to approve request'}), 500


@app.route('/api/admin/vehicle-verification/<int:request_id>/reject', methods=['POST'])
@app.route('/api/admin/vehicle-verification/reject', methods=['POST'])
@require_admin
def admin_reject_vehicle_verification(request_id=None):
    """Admin: Reject vehicle verification request"""
    _ensure_vehicle_verification_table()
    data = request.get_json(silent=True) or {}
    req_id = request_id or data.get('requestId') or data.get('request_id') or data.get('id')
    reason = (data.get('reason') or 'Documents could not be validated.').strip()
    if not req_id:
        return jsonify({'success': False, 'message': 'Request ID is required'}), 400

    now = datetime.datetime.now()
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f'''
                SELECT id, user_id, user_name, skills, status
                FROM vehicle_verification_requests
                WHERE id = {PH}
            ''', (req_id,))
            row = cursor.fetchone()
            if not row:
                return jsonify({'success': False, 'message': 'Verification request not found'}), 404

            req = dict_from_row(row)
            user_id = str(req.get('user_id'))

            cursor.execute(f'''
                UPDATE vehicle_verification_requests
                SET status = 'rejected', notes = {PH}, updated_at = {PH}
                WHERE id = {PH}
            ''', (reason, now, req_id))

            cursor.execute(f'''
                UPDATE users
                SET vehicle_verification_status = 'rejected',
                    vehicle_verification_rejected_at = {PH},
                    vehicle_verification_reject_reason = {PH}
                WHERE id = {PH}
            ''', (now, reason, user_id))

            notif_title = 'Vehicle Verification Rejected 🚗'
            notif_body = (
                f'Your vehicle verification request was not approved: {reason}. '
                'You can reapply with valid DL & RC documents after 24 hours.'
            )
            _safe_insert_verification_notif(
                cursor,
                user_id,
                'vehicle_verification_rejected',
                notif_title,
                notif_body,
                now,
            )

            conn.commit()

        _run_async_bg(
            send_fcm_to_user,
            user_id,
            notif_title,
            notif_body,
            {'type': 'vehicle_verification_rejected', 'status': 'rejected'},
        )

        return jsonify({'success': True, 'message': 'Vehical verification request rejected.'})
    except Exception as e:
        print(f"[ADMIN VEHICLE VERIFICATION REJECT ERROR] {e}")
        return jsonify({'success': False, 'message': 'Failed to reject verification request'}), 500


# ========================================
# AI TEAM PANEL INTEGRATION ROUTES
# ========================================

_AI_TEAM_TOKEN = os.environ.get('WORKMATE_AI_TOKEN', 'workmate-ai-internal-2026')

def _require_ai_token(f):
    """Simple token auth for internal AI team calls (no JWT needed)."""
    from functools import wraps
    @wraps(f)
    def _inner(*args, **kwargs):
        token = request.headers.get('X-AI-Token', '')
        if token != _AI_TEAM_TOKEN:
            return jsonify({'success': False, 'message': 'Unauthorized'}), 401
        return f(*args, **kwargs)
    return _inner


@app.route('/api/internal/send-fcm', methods=['POST'])
@_require_ai_token
def internal_send_fcm():
    """Internal relay for WorkmateAdmin / internal services to dispatch FCM pushes."""
    data = request.get_json(silent=True) or {}
    user_id = data.get('user_id') or data.get('userId')
    title = (data.get('title') or '').strip()
    body = (data.get('body') or '').strip()
    notif_type = (data.get('type') or 'general').strip()
    channel = (data.get('channel') or 'workmate4u_main').strip()
    extra_data = data.get('data') if isinstance(data.get('data'), dict) else {}

    if not user_id or not title:
        return jsonify({'success': False, 'message': 'user_id and title are required'}), 400

    payload = {'type': notif_type, **{str(k): str(v) for k, v in extra_data.items() if v is not None}}
    sent = send_fcm_to_user(str(user_id), title, body, data=payload, channel=channel)
    return jsonify({'success': bool(sent)}), (200 if sent else 200)


@app.route('/api/internal/support-event', methods=['POST'])
@_require_ai_token
def internal_support_event():
    """Internal relay for WorkmateAdmin to broadcast Socket.IO + FCM updates after writing to shared DB."""
    data = request.get_json(silent=True) or {}
    ticket_id = str(data.get('ticket_id') or '').strip()
    event_name = str(data.get('event') or 'support:new_message').strip()
    payload = data.get('payload') if isinstance(data.get('payload'), dict) else {}
    user_id = data.get('user_id')
    fcm_title = (data.get('fcm_title') or '').strip()
    fcm_body = (data.get('fcm_body') or '').strip()

    if ticket_id:
        _emit_support_socket(event_name, ticket_id, payload)
    if user_id and fcm_title:
        try:
            send_fcm_to_user(
                str(user_id),
                fcm_title,
                fcm_body,
                data={'type': 'support_chat', 'ticket_id': ticket_id},
            )
        except Exception:
            pass
    return jsonify({'success': True}), 200


@app.route('/api/ai-team/actions', methods=['GET'])
@require_admin
def ai_team_actions_list():
    """Admin: list all actions taken by the AI team (audit log entries from ai_team)."""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f"""
                SELECT id, action, resource_type, resource_id, details, created_at
                FROM admin_audit_log
                WHERE admin_id = 'ai_team'
                ORDER BY created_at DESC
                LIMIT 100
            """)
            rows = cursor.fetchall()
            actions = []
            for r in rows:
                row = dict_from_row(r)
                actions.append({
                    'id':            row.get('id'),
                    'action':        row.get('action'),
                    'resource_type': row.get('resource_type'),
                    'resource_id':   row.get('resource_id'),
                    'details':       row.get('details'),
                    'created_at':    str(row.get('created_at', ''))[:16],
                })
        return jsonify({'success': True, 'actions': actions})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/ai-team/flagged-tasks', methods=['GET'])
@require_admin
def ai_team_flagged_tasks():
    """Admin: list all tasks currently flagged or suspicious by the AI fraud agent."""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(f"""
                SELECT t.id, t.title, t.description, t.price, t.status, t.category,
                       t.posted_at, u.name AS poster_name, u.email AS poster_email
                FROM tasks t
                JOIN users u ON t.posted_by = u.id
                WHERE t.status IN ('flagged', 'suspicious', 'removed')
                ORDER BY t.posted_at DESC
                LIMIT 50
            """)
            rows = cursor.fetchall()
            tasks = []
            for r in rows:
                row = dict_from_row(r)
                tasks.append({
                    'id':           row.get('id'),
                    'title':        row.get('title'),
                    'description':  str(row.get('description') or '')[:100],
                    'price':        row.get('price'),
                    'status':       row.get('status'),
                    'category':     row.get('category'),
                    'posted_at':    str(row.get('posted_at', ''))[:16],
                    'poster_name':  row.get('poster_name'),
                    'poster_email': row.get('poster_email'),
                })
        return jsonify({'success': True, 'tasks': tasks})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/ai-team/reports', methods=['GET'])
@require_admin
def ai_team_get_reports():
    """Admin: get agent reports optionally filtered by agent_id."""
    agent_id = request.args.get('agent_id', '').strip()
    limit = min(int(request.args.get('limit', 50)), 200)
    try:
        with get_db() as (cursor, conn):
            if agent_id:
                cursor.execute(f"""
                    SELECT id, action, resource_id, details, created_at
                    FROM admin_audit_log
                    WHERE admin_id = 'ai_team'
                      AND resource_type = 'ai_agent'
                      AND action LIKE 'agent_report:%'
                      AND resource_id = {PH}
                    ORDER BY created_at DESC
                    LIMIT {PH}
                """, (agent_id, limit))
            else:
                cursor.execute(f"""
                    SELECT id, action, resource_id, details, created_at
                    FROM admin_audit_log
                    WHERE admin_id = 'ai_team'
                      AND resource_type = 'ai_agent'
                      AND action LIKE 'agent_report:%'
                    ORDER BY created_at DESC
                    LIMIT {PH}
                """, (limit,))
            rows = cursor.fetchall()
            import json as _json
            reports = []
            for r in rows:
                row = dict_from_row(r)
                try:
                    details = _json.loads(row.get('details', '{}') or '{}')
                except Exception:
                    details = {}
                reports.append({
                    'id':         row.get('id'),
                    'agent_id':   row.get('resource_id'),
                    'status':     (row.get('action', '') or '').split(':')[-1],
                    'title':      details.get('title', ''),
                    'summary':    details.get('summary', ''),
                    'stats':      details.get('stats', {}),
                    'created_at': str(row.get('created_at', ''))[:16],
                })
        return jsonify({'success': True, 'reports': reports})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/ai-team/fixes', methods=['GET'])
@require_admin
def ai_team_get_fixes():
    """Admin: get actions/fixes taken by the AI team, optionally filtered by agent_id stored in details."""
    agent_id = request.args.get('agent_id', '').strip()
    limit = min(int(request.args.get('limit', 50)), 200)
    try:
        with get_db() as (cursor, conn):
            if agent_id:
                # Filter: action must NOT be an agent_report, and details must contain the agent_id
                if config.USE_POSTGRES:
                    cursor.execute(f"""
                        SELECT id, action, resource_type, resource_id, details, created_at
                        FROM admin_audit_log
                        WHERE admin_id = 'ai_team'
                          AND action NOT LIKE 'agent_report:%'
                          AND details::text LIKE {PH}
                        ORDER BY created_at DESC
                        LIMIT {PH}
                    """, (f'%{agent_id}%', limit))
                else:
                    cursor.execute(f"""
                        SELECT id, action, resource_type, resource_id, details, created_at
                        FROM admin_audit_log
                        WHERE admin_id = 'ai_team'
                          AND action NOT LIKE 'agent_report:%'
                          AND details LIKE {PH}
                        ORDER BY created_at DESC
                        LIMIT {PH}
                    """, (f'%{agent_id}%', limit))
            else:
                cursor.execute(f"""
                    SELECT id, action, resource_type, resource_id, details, created_at
                    FROM admin_audit_log
                    WHERE admin_id = 'ai_team'
                      AND action NOT LIKE 'agent_report:%'
                    ORDER BY created_at DESC
                    LIMIT {PH}
                """, (limit,))
            rows = cursor.fetchall()
            import json as _json
            fixes = []
            for r in rows:
                row = dict_from_row(r)
                try:
                    details = _json.loads(row.get('details', '{}') or '{}')
                except Exception:
                    details = {}
                fixes.append({
                    'id':            row.get('id'),
                    'action':        row.get('action'),
                    'resource_type': row.get('resource_type'),
                    'resource_id':   row.get('resource_id'),
                    'details':       details,
                    'created_at':    str(row.get('created_at', ''))[:16],
                })
        return jsonify({'success': True, 'fixes': fixes})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


@app.route('/api/ai-team/report', methods=['POST'])
def ai_team_receive_report():
    """AI Team Panel posts its agent reports here so admin panel can display them.
    Auth: X-AI-Token header. No JWT required (internal service-to-service)."""
    token = request.headers.get('X-AI-Token', '')
    if token != _AI_TEAM_TOKEN:
        return jsonify({'success': False, 'message': 'Unauthorized'}), 401

    data = request.get_json() or {}
    report = data.get('report', {})
    if not report or not report.get('agent_id'):
        return jsonify({'success': False, 'message': 'Invalid report payload'}), 400

    try:
        with get_db() as (cursor, conn):
            import json as _json
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            # Store in admin_audit_log as a JSON blob for now
            cursor.execute(f"""
                INSERT INTO admin_audit_log
                    (admin_id, action, resource_type, resource_id, details, created_at)
                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
            """, (
                'ai_team',
                f"agent_report:{report.get('status','info')}",
                'ai_agent',
                report.get('agent_id'),
                _json.dumps({
                    'title':   report.get('title', ''),
                    'summary': report.get('summary', ''),
                    'status':  report.get('status', 'info'),
                    'stats':   report.get('stats', {}),
                    'fixes':   report.get('fixes', []),
                }, ensure_ascii=False)[:4000],
                now,
            ))
        return jsonify({'success': True, 'message': 'Report stored'})
    except Exception as e:
        return jsonify({'success': False, 'message': str(e)}), 500


# ========================================
# PUBLIC PLATFORM STATS (no auth required)
# ========================================

@app.route('/api/platform-stats', methods=['GET'])
@rate_limit('30 per minute')
def platform_stats():
    """Return real-time platform statistics for the hero section (public, cached)."""
    try:
        with get_db() as (cursor, conn):
            # Count tasks in any "finished work" state. After a task is paid by the
            # poster it transitions completed -> paid, so we must include both to
            # avoid the counter shrinking over time.
            cursor.execute(f'''
                SELECT
                    (SELECT COUNT(*) FROM users) AS total_users,
                    (SELECT COUNT(*) FROM tasks WHERE status IN ('completed', 'paid')) AS completed_tasks,
                    (SELECT COALESCE(SUM(total_earned), 0) FROM wallets) AS total_earned
            ''')
            row = cursor.fetchone()
            if row:
                r = dict_from_row(row) if not isinstance(row, dict) else row
                return jsonify({
                    'success': True,
                    'users': int(r.get('total_users', 0)),
                    'completedTasks': int(r.get('completed_tasks', 0)),
                    'totalEarned': float(r.get('total_earned', 0))
                })
        return jsonify({'success': False}), 500
    except Exception as e:
        print(f"[PLATFORM STATS] Error: {e}")
        return jsonify({'success': False}), 500


# ========================================
# GOOGLE SOCIAL LOGIN
# ========================================

@app.route('/api/config/google-client-id', methods=['GET'])
def get_google_client_id():
    """Return the Google Client ID for frontend initialization."""
    client_id = os.environ.get('GOOGLE_CLIENT_ID', '')
    if not client_id:
        return jsonify({'success': False, 'message': 'Google Sign-In not configured'}), 404
    return jsonify({'success': True, 'clientId': client_id})


def _ensure_google_auth_schema():
    """Ensure Google auth columns/tables exist before running login queries.

    Retries once after calling init_db() if the users table does not exist yet
    (race condition during cold start while background init_db thread is still
    running).  Errors are re-raised so the caller can surface an HTTP 503.
    """
    global _google_auth_schema_ensured
    if _google_auth_schema_ensured:
        return

    import time as _time_sch
    for _attempt in range(2):
        try:
            with get_db() as (cursor, conn):
                cursor.execute('ALTER TABLE users ADD COLUMN IF NOT EXISTS google_id VARCHAR(255) UNIQUE')
                cursor.execute("ALTER TABLE users ADD COLUMN IF NOT EXISTS auth_provider VARCHAR(20) DEFAULT 'email'")
                cursor.execute('ALTER TABLE users ADD COLUMN IF NOT EXISTS email_verified BOOLEAN DEFAULT FALSE')
                cursor.execute('''
                    CREATE TABLE IF NOT EXISTS deleted_accounts (
                        email VARCHAR(255) PRIMARY KEY,
                        google_id VARCHAR(255),
                        deleted_at TIMESTAMP DEFAULT NOW(),
                        deleted_by VARCHAR(20) DEFAULT 'admin'
                    )
                ''')
                # Add deleted_by column if table already exists without it
                try:
                    cursor.execute("ALTER TABLE deleted_accounts ADD COLUMN IF NOT EXISTS deleted_by VARCHAR(20) DEFAULT 'self'")
                    # All existing rows were written by users self-deleting — mark them 'self'
                    # so they are NOT blocked from re-registering.
                    cursor.execute("UPDATE deleted_accounts SET deleted_by = 'self' WHERE deleted_by IS NULL OR deleted_by = 'admin'")
                except Exception:
                    pass
                cursor.execute('''
                    CREATE INDEX IF NOT EXISTS idx_deleted_accounts_google_id
                    ON deleted_accounts (google_id) WHERE google_id IS NOT NULL
                ''')
            _google_auth_schema_ensured = True
            return
        except Exception as _sch_exc:
            if _attempt == 0:
                _sch_err = str(_sch_exc).lower()
                if any(k in _sch_err for k in ['relation', 'does not exist', 'no such table', 'undefined table']):
                    # Tables not created yet — background init_db may still be
                    # running on cold start. Trigger a synchronous init and retry.
                    print(f'[GOOGLE AUTH SCHEMA] users table missing, running init_db: {_sch_exc}')
                    try:
                        init_db()
                    except Exception as _init_e:
                        print(f'[GOOGLE AUTH SCHEMA] init_db failed: {_init_e}')
                    _time_sch.sleep(0.5)
                    continue
            # Second attempt or unexpected error — propagate to caller
            raise

@app.route('/api/auth/google', methods=['POST'])
@rate_limit('10 per minute')
def google_login():
    """Login or register via Google ID token"""
    data = request.get_json(silent=True) or {}
    id_token = data.get('credential', '')
    # Optional registration fields (collected via Flutter onboarding)
    reg_phone = (data.get('phone') or '').strip()
    raw_reg_dob = data.get('dob')
    reg_dob = raw_reg_dob.strip() if isinstance(raw_reg_dob, str) else raw_reg_dob
    reg_referral = (data.get('referral_code') or '').strip()
    reg_terms_at = data.get('terms_accepted_at') or None
    reg_terms_ver = (data.get('terms_version') or TERMS_VERSION).strip() or TERMS_VERSION
    reg_name_override = (data.get('name') or '').strip()  # name confirmed in onboarding
    reg_gender_raw = (data.get('gender') or '').strip().lower()
    reg_gender_val = reg_gender_raw if reg_gender_raw in ('male', 'female', 'other') else None
    reg_loc_consent = bool(data.get('location_tracking_consent', False))
    defer_registration = bool(data.get('defer_registration', False))

    if not id_token:
        return jsonify({'success': False, 'message': 'Google credential is required'}), 400

    # Strictly reject underage (<18) or malformed DOB if supplied on /auth/google
    validated_reg_dob = None
    if reg_dob is not None and str(reg_dob).strip() != '':
        dob_ok, normalized_dob, dob_err = validate_adult_dob(str(reg_dob))
        if not dob_ok:
            return jsonify({'success': False, 'message': dob_err}), 400
        validated_reg_dob = normalized_dob

    try:
        # Ensure Google auth schema is ready. Return 503 if the DB isn't up
        # yet (background init_db may still be running on cold start); the
        # Netlify proxy retries automatically on 5xx.
        try:
            _ensure_google_auth_schema()
        except Exception as _sch_e:
            print(f'[GOOGLE LOGIN] Schema ensure failed: {_sch_e}')
            return jsonify({'success': False, 'message': 'Login service is starting up. Please try again in a few seconds.'}), 503

        # Verify Google ID token
        import urllib.request
        import urllib.error
        import json as json_mod
        # Use Google's tokeninfo endpoint to verify
        token_url = f'https://oauth2.googleapis.com/tokeninfo?id_token={id_token}'
        req = urllib.request.Request(token_url)
        with urllib.request.urlopen(req, timeout=10) as resp:
            google_data = json_mod.loads(resp.read().decode())

        # Verify the token audience matches our client ID
        expected_client_id = os.environ.get('GOOGLE_CLIENT_ID', '')
        token_aud = google_data.get('aud', '')
        if expected_client_id and token_aud != expected_client_id:
            return jsonify({'success': False, 'message': 'Invalid token audience'}), 401

        google_id = google_data.get('sub')
        email = google_data.get('email', '').strip().lower()
        name = google_data.get('name', '')
        picture = google_data.get('picture', '')

        if not google_id or not email:
            return jsonify({'success': False, 'message': 'Invalid Google token'}), 401

        _g_req_app_type = _extract_app_type(data)

        # Retry DB block for transient startup/connectivity failures.
        user = None
        is_new_user = False
        for db_attempt in range(2):
            try:
                with get_db() as (cursor, conn):
                    # Check if user exists by google_id
                    cursor.execute(f'SELECT id FROM users WHERE google_id = {PH}', (google_id,))
                    existing = cursor.fetchone()

                    if existing:
                        # Existing Google user — login (no invite code needed)
                        user_id = dict_from_row(existing)['id']
                        last_login = datetime.datetime.now(datetime.timezone.utc).isoformat()
                        cursor.execute(f'UPDATE users SET last_login = {PH} WHERE id = {PH}', (last_login, user_id))
                    else:
                        # Block re-registration only for admin-deleted/banned accounts.
                        # Users who self-deleted (deleted_by='self') can freely re-register.
                        cursor.execute(
                            f"SELECT email, deleted_by FROM deleted_accounts WHERE (LOWER(TRIM(COALESCE(email, ''))) = {PH} OR google_id = {PH}) AND deleted_by != 'self'",
                            (email, google_id)
                        )
                        if cursor.fetchone():
                            return jsonify({'success': False, 'message': 'This account has been removed. Contact support if you believe this is a mistake.'}), 403

                        # Check if email already registered (case-insensitive, link accounts — also no invite needed)
                        if _g_req_app_type == 'partner':
                            cursor.execute(
                                f"""SELECT u.id FROM users u
                                    LEFT JOIN partner_stores ps ON CAST(ps.owner_partner_id AS VARCHAR) = CAST(u.id AS VARCHAR)
                                    WHERE LOWER(TRIM(COALESCE(u.email, ''))) = {PH}
                                    ORDER BY
                                        CASE LOWER(COALESCE(u.partner_onboarding_status, 'none'))
                                            WHEN 'verified' THEN 0
                                            WHEN 'approved' THEN 0
                                            WHEN 'pending' THEN 1
                                            WHEN 'rejected' THEN 2
                                            ELSE 3
                                        END,
                                        CASE WHEN ps.id IS NOT NULL THEN 0 ELSE 1 END,
                                        CASE WHEN COALESCE(u.partner_category, '') != '' THEN 0 ELSE 1 END,
                                        u.id DESC
                                    LIMIT 1""",
                                (email,),
                            )
                        else:
                            cursor.execute(f"SELECT id FROM users WHERE LOWER(TRIM(COALESCE(email, ''))) = {PH} LIMIT 1", (email,))
                        email_user = cursor.fetchone()

                        if email_user:
                            user_id = dict_from_row(email_user)['id']
                            # Guard against linking a Google ID already attached to a different account.
                            cursor.execute(f'SELECT id FROM users WHERE google_id = {PH}', (google_id,))
                            existing_google_owner = cursor.fetchone()
                            if existing_google_owner and dict_from_row(existing_google_owner)['id'] != user_id:
                                return jsonify({
                                    'success': False,
                                    'message': 'This Google account is already linked to another user.'
                                }), 409
                            cursor.execute(f'''
                                UPDATE users SET google_id = {PH}, auth_provider = 'google'
                                WHERE id = {PH}
                            ''', (google_id, user_id))
                        else:
                            # Defer creating the DB user row until consent/DOB onboarding is completed
                            if defer_registration and (not validated_reg_dob or not reg_terms_at):
                                return jsonify({
                                    'success': True,
                                    'needsRegistration': True,
                                    'isNewUser': True,
                                    'pendingGoogleUser': {
                                        'email': email,
                                        'name': name,
                                        'avatar': picture,
                                        'googleId': google_id,
                                    },
                                }), 200
                            # Register new Google user
                            is_new_user = True
                            user_id = generate_user_id()
                            joined_at = datetime.datetime.now(datetime.timezone.utc).isoformat()
                            # Google users get a random password (they never use it)
                            random_pw = generate_password_hash(secrets.token_hex(32), method='pbkdf2:sha256')
                            # Use onboarding-confirmed name if provided, else Google profile name
                            final_name = reg_name_override if reg_name_override else name
                            terms_at = reg_terms_at or joined_at
                            # DOB already validated as 18+ if supplied
                            dob_value = validated_reg_dob
                            # Enforce single-account-per-phone rule (prevent duplicate accounts via Google)
                            if reg_phone:
                                ok_dup, dup_msg = _check_identity_duplicates(cursor, None, phone=reg_phone)
                                if not ok_dup:
                                    return jsonify({'success': False, 'message': dup_msg}), 409
                            try:
                                _ensure_terms_columns()
                                _ensure_gender_column()
                            except Exception:
                                pass
                            cursor.execute(f'''
                                INSERT INTO users (id, name, email, password_hash, google_id, auth_provider,
                                                  email_verified, profile_photo, joined_at,
                                                  phone, dob, gender, terms_accepted_at, terms_version, location_tracking_consent)
                                VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH}, {PH},
                                        {PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                            ''', (user_id, final_name, email, random_pw, google_id, 'google',
                                  True, picture, joined_at,
                                  reg_phone or None, dob_value, reg_gender_val, terms_at, reg_terms_ver, reg_loc_consent))

                            # Create wallet (for Partner, deferred until Admin approves onboarding)
                            _g_app_type = _extract_app_type(data)
                            if _g_app_type != 'partner':
                                cursor.execute(f'''
                                    INSERT INTO wallets (user_id, wallet_role, balance, created_at)
                                    VALUES ({PH}, 'poster', 0, {PH})
                                    ON CONFLICT (user_id, wallet_role) DO NOTHING
                                ''', (user_id, joined_at))

                            # Apply referral code bonus if provided (for non-partner; partner deferred until approval)
                            if reg_referral and _g_app_type != 'partner':
                                try:
                                    cursor.execute(f'SELECT id, name FROM users WHERE referral_code = {PH}', (reg_referral,))
                                    referrer = cursor.fetchone()
                                    if referrer:
                                        referrer = dict_from_row(referrer)
                                        referrer_id = referrer['id']
                                        reward = 50  # ₹50 signup bonus
                                        ref_now = datetime.datetime.now(datetime.timezone.utc).isoformat()
                                        cursor.execute(f'''
                                            INSERT INTO referrals (referrer_id, referred_id, referral_code, reward_amount, created_at)
                                            VALUES ({PH}, {PH}, {PH}, {PH}, {PH})
                                        ''', (referrer_id, user_id, reg_referral, reward, ref_now))
                                        cursor.execute(f'UPDATE users SET referred_by = {PH} WHERE id = {PH}', (referrer_id, user_id))
                                        # Give new user a wallet bonus
                                        cursor.execute(f'UPDATE wallets SET balance = balance + {PH}, total_cashback = total_cashback + {PH} WHERE user_id = {PH}',
                                                       (reward, reward, user_id))
                                        cursor.execute(f'''
                                            INSERT INTO wallet_transactions (wallet_id, user_id, type, amount, balance_after, description, created_at)
                                            SELECT id, {PH}, 'referral_bonus', {PH}, balance, {PH}, {PH} FROM wallets WHERE user_id = {PH}
                                        ''', (user_id, reward, f'Referral signup bonus from {referrer["name"]}', ref_now, user_id))
                                except Exception as _ref_e:
                                    print(f'[GOOGLE LOGIN] Referral apply error (non-fatal): {_ref_e}')

                    user = get_user_by_id(user_id)
                    if user and user.get('is_banned'):
                        return jsonify({'success': False, 'message': 'Account is banned'}), 403
                    if is_confirmed_underage_user(user):
                        return jsonify({'success': False, 'message': MIN_AGE_ERROR_MESSAGE}), 403
                break
            except Exception as db_exc:
                err = str(db_exc).lower()
                if any(k in err for k in ['unique constraint', 'duplicate key value', 'already exists']):
                    return jsonify({
                        'success': False,
                        'message': 'This Google account is already linked. Please sign in with the linked account.'
                    }), 409
                # If schema is not ready yet (cold deploy / partial migration),
                # run init and retry once before failing the request.
                schema_missing = any(k in err for k in [
                    'relation', 'does not exist', 'undefined table', 'undefined column',
                    'no such table', 'no such column'
                ])
                if schema_missing and db_attempt == 0:
                    try:
                        init_db()
                    except Exception:
                        pass
                    import time as _time
                    _time.sleep(0.6)
                    continue
                transient = any(k in err for k in ['could not connect', 'connection', 'timeout', 'server closed', 'operationalerror', 'database'])
                if transient and db_attempt == 0:
                    import time as _time
                    _time.sleep(0.8)
                    continue
                raise

        app_type = _extract_app_type(data)
        sess_col = _session_col_for_app(app_type)
        _ensure_partner_session_col()
        with get_db() as (cursor, conn):
            cursor.execute(
                f'UPDATE users SET last_login = {PH}, {sess_col} = {PH} WHERE id = {PH}',
                (datetime.datetime.now(datetime.timezone.utc).isoformat(), secrets.token_hex(32), user_id),
            )
            conn.commit()
        if app_type == 'partner':
            try:
                from partner_marketplace import enforce_partner_verification_24h_timeout
                enforce_partner_verification_24h_timeout(user_id)
            except Exception:
                pass
        user = get_user_by_id(user_id)
        partner_accounts = _find_partner_accounts_for_user(user) if app_type == 'partner' else []
        if (
            app_type == 'partner'
            and len(partner_accounts) == 1
            and str(partner_accounts[0]['id']) != str(user_id)
            and _normalize_partner_onboarding_status(user, app_type='partner') == 'none'
        ):
            user_id = partner_accounts[0]['id']
            with get_db() as (cursor, conn):
                cursor.execute(
                    f'UPDATE users SET last_login = {PH}, {sess_col} = {PH} WHERE id = {PH}',
                    (datetime.datetime.now(datetime.timezone.utc).isoformat(), secrets.token_hex(32), user_id),
                )
                conn.commit()
            user = get_user_by_id(user_id)
        resp_user = user_to_response(user, app_type=app_type)
        if app_type != 'partner' or resp_user.get('partnerOnboardingStatus') == 'verified':
            _ensure_role_profile(user_id, app_type, name)
        token = generate_jwt_token(user_id, email, app_type=app_type)

        return jsonify({
            'success': True,
            'message': 'Google login successful',
            'token': token,
            'appType': app_type,
            'user': resp_user,
            'isNewUser': is_new_user,
            'hasMultiplePartnerAccounts': len(partner_accounts) > 1,
            'partnerAccounts': partner_accounts,
        })

    except urllib.error.URLError:
        return jsonify({'success': False, 'message': 'Could not verify Google token'}), 401
    except Exception as e:
        print(f"[GOOGLE LOGIN] Error: {e}")
        import traceback
        traceback.print_exc()
        err = str(e).lower()
        if any(k in err for k in [
            'could not connect', 'connection', 'timeout', 'server closed',
            'operationalerror', 'database', 'relation', 'does not exist',
            'no such table', 'undefined table',
        ]):
            return jsonify({'success': False, 'message': 'Login service is warming up. Please try again in a few seconds.'}), 503
        return jsonify({'success': False, 'message': 'Google login failed'}), 500


# ========================================
# PUSH NOTIFICATION SUBSCRIPTIONS
# ========================================

@app.route('/api/push/vapid-key', methods=['GET'])
def get_vapid_key():
    """Return the VAPID public key so the frontend can subscribe."""
    return jsonify({'success': True, 'publicKey': VAPID_PUBLIC_KEY})


@app.route('/api/push/subscribe', methods=['POST'])
@require_auth
def push_subscribe():
    """Save (or update) a push subscription for the authenticated user."""
    data = request.get_json() or {}
    subscription = data.get('subscription')
    if not subscription:
        return jsonify({'success': False, 'message': 'No subscription object provided'}), 400
    lat = data.get('lat')
    lng = data.get('lng')
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    try:
        with get_db() as (cursor, conn):
            _p_app = _extract_app_type(data)
            cursor.execute(
                f'''INSERT INTO push_subscriptions (user_id, app_type, subscription_json, created_at, lat, lng)
                    VALUES ({PH}, {PH}, {PH}, {PH}, {PH}, {PH})
                    ON CONFLICT (user_id, app_type) DO UPDATE
                        SET subscription_json = EXCLUDED.subscription_json,
                            lat = EXCLUDED.lat,
                            lng = EXCLUDED.lng''',
                (str(request.user_id), _p_app, json.dumps(subscription), now, lat, lng)
            )
        return jsonify({'success': True})
    except Exception as e:
        print(f'[push] subscribe error: {e}')
        return jsonify({'success': False, 'message': 'Could not save subscription'}), 500


@app.route('/api/push/unsubscribe', methods=['POST'])
@require_auth
def push_unsubscribe():
    """Remove the push subscription for the authenticated user."""
    try:
        with get_db() as (cursor, conn):
            cursor.execute(
                f'DELETE FROM push_subscriptions WHERE user_id = {PH}',
                (str(request.user_id),)
            )
        return jsonify({'success': True})
    except Exception as e:
        print(f'[push] unsubscribe error: {e}')
        return jsonify({'success': False, 'message': 'Error removing subscription'}), 500


# Register Partner, Store & Escrow Blueprint + Background Sweeper
try:
    from partner_marketplace import partner_bp, start_marketplace_sweeper
    app.register_blueprint(partner_bp)
    start_marketplace_sweeper()
    print("✅ Partner Marketplace & Escrow blueprint registered")
except Exception as _bp_err:
    print(f"⚠️  Could not register partner_marketplace blueprint: {_bp_err}")

# Register Workmate4U Onboarding App Blueprint
try:
    from onboarding_api import onboarding_bp
    app.register_blueprint(onboarding_bp)
    print("✅ Workmate4U Onboarding App blueprint registered")
except Exception as _onb_err:
    print(f"⚠️  Could not register onboarding_api blueprint: {_onb_err}")


# Wrap Flask's wsgi_app with Socket.IO while keeping `app` a Flask instance so BOTH
# `server:app` (including any dashboard Start Command) and `server:wsgi_app` serve /socket.io/!
app.wsgi_app = WSGIApp(socketio, app.wsgi_app)
wsgi_app = app


# ========================================
# RUN SERVER
# ========================================

if __name__ == '__main__':
    import sys
    import os
    
    # Initialize database
    init_db()
    
    # Try to run cleanup on startup (but don't crash if it fails)
    try:
        cleanup_old_tasks()
    except Exception as cleanup_error:
        print(f"⚠️  Cleanup failed at startup (non-fatal): {cleanup_error}")
    
    # Clear expired timer suspensions on startup + start periodic cleanup
    try:
        cleanup_expired_suspensions()
        import threading
        t = threading.Thread(target=_run_periodic_cleanup, daemon=True)
        t.start()
        print("✅ Periodic suspension cleanup thread started (every 5 min)")
    except Exception as susp_error:
        print(f"⚠️  Suspension cleanup failed at startup (non-fatal): {susp_error}")
    
    # Get port from environment (Railway/Render provide this)
    port = int(os.environ.get('PORT', 5000))
    
    print("=" * 50)
    print(f"🚀 {config.APP_NAME} Backend Server")
    print("=" * 50)
    print(f"📍 Running on: http://0.0.0.0:{port}")
    print(f"📚 API Docs: /api/health")
    print("💾 Database: PostgreSQL")
    print("=" * 50)
    
    # Run Werkzeug WSGI server with both Flask REST and /socket.io/ mounted
    from werkzeug.serving import run_simple
    run_simple('0.0.0.0', port, wsgi_app, use_reloader=False, threaded=True)

