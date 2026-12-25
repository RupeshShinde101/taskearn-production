"""
Database module for TaskEarn
PostgreSQL-only database backend
"""

import os
import datetime
from contextlib import contextmanager
from config import get_config

config = get_config()

# Try to import psycopg2 for PostgreSQL
try:
    import psycopg2
    from psycopg2.extras import RealDictCursor
    POSTGRES_AVAILABLE = True
except ImportError:
    POSTGRES_AVAILABLE = False
    print("❌ psycopg2 not installed")


# ========================================
# DATABASE CONNECTION
# ========================================

def _build_secure_dsn(database_url: str, connect_timeout: int = 3) -> str:
    """
    Build a DSN for Railway PostgreSQL.

    Railway private networking (*.railway.internal):
      - No TLS on the internal network → sslmode=disable
      - "Connection terminated unexpectedly" is caused by sslmode=require/prefer
        sending a TLS handshake that the private Postgres instance rejects.

    Railway public proxy (*.proxy.rlwy.net or external host):
      - TLS is terminated at the proxy layer, not on Postgres itself.
      - sslmode=require causes the same "Connection terminated unexpectedly"
        because the Postgres process behind the proxy doesn't speak TLS.
      - sslmode=prefer tries TLS and silently falls back → safe.

    Rule: use disable for internal hostnames, prefer for everything else.
    """
    import urllib.parse as _up
    parsed = _up.urlparse(database_url)
    qs = dict(_up.parse_qsl(parsed.query))

    # Detect Railway private-network hostnames
    hostname = parsed.hostname or ''
    is_private = (
        hostname.endswith('.railway.internal')
        or hostname == 'postgres.railway.internal'
        or hostname.endswith('.internal')
    )

    if 'sslmode' not in qs:
        qs['sslmode'] = 'disable' if is_private else 'prefer'

    # Fail fast on network issues
    qs.setdefault('connect_timeout', str(connect_timeout))
    new_query = _up.urlencode(qs)
    secured = parsed._replace(query=new_query)
    return _up.urlunparse(secured)


def get_postgres_connection(retries: int = 2, delay: float = 0.3, connect_timeout: int = 3,
                            database_url: str = None):
    """
    Get a PostgreSQL connection with retry logic for transient Railway
    proxy drops (e.g. during deploys or idle-connection recycling).

    Pass database_url to override the default DATABASE_URL (used by admin routes
    to connect via the public proxy URL instead of the internal hostname).
    """
    if not POSTGRES_AVAILABLE:
        raise Exception("PostgreSQL driver not installed")

    import time as _time

    url = database_url or config.DATABASE_URL
    dsn = _build_secure_dsn(url, connect_timeout=connect_timeout)
    last_exc = None
    for attempt in range(1, retries + 1):
        try:
            conn = psycopg2.connect(dsn)
            with conn.cursor() as _cur:
                # Enforce a per-statement timeout (30 s is generous for this app)
                _cur.execute("SET statement_timeout = '30s'")
                _cur.execute("SET search_path = public")
            conn.commit()
            return conn
        except psycopg2.OperationalError as exc:
            last_exc = exc
            if attempt < retries:
                print(f"⚠️  DB connection attempt {attempt} failed: {exc} — retrying in {delay}s")
                _time.sleep(delay)
                delay *= 2  # exponential back-off
            else:
                print(f"❌  DB connection failed after {retries} attempts: {exc}")
    raise last_exc


@contextmanager
def get_db():
    """
    Get PostgreSQL database connection.

    When called from an admin route (require_admin sets flask.g.use_admin_db = True),
    automatically uses ADMIN_DATABASE_URL (public proxy) instead of DATABASE_URL
    (internal hostname) so admin-panel requests work even when private networking
    DNS is unavailable.
    """
    conn = None
    try:
        if not POSTGRES_AVAILABLE:
            raise RuntimeError("PostgreSQL driver not installed")

        # Check if this is an admin-context request (set by require_admin decorator)
        db_url = None
        try:
            from flask import g as _g
            if getattr(_g, 'use_admin_db', False):
                db_url = config.ADMIN_DATABASE_URL
        except RuntimeError:
            pass  # Outside request context — use default URL

        conn = get_postgres_connection(database_url=db_url)
        cursor = conn.cursor(cursor_factory=RealDictCursor)

        yield cursor, conn
    except Exception as e:
        if conn:
            conn.rollback()
        raise e
    else:
        # Only commit if no exception occurred
        if conn:
            conn.commit()
    finally:
        if conn:
            conn.close()


# ========================================
# DATABASE INITIALIZATION
# ========================================

def init_postgres_db():
    """Initialize PostgreSQL database tables"""
    try:
        conn = get_postgres_connection()
        cursor = conn.cursor()
        
        print("[DB] Creating PostgreSQL tables...")
        
        # Users table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS users (
                id VARCHAR(50) PRIMARY KEY,
                name VARCHAR(255) NOT NULL,
                email VARCHAR(255) UNIQUE NOT NULL,
                password_hash VARCHAR(255) NOT NULL,
                phone VARCHAR(20),
                dob VARCHAR(20),
                rating DECIMAL(3,2) DEFAULT 5.0,
                tasks_posted INTEGER DEFAULT 0,
                tasks_completed INTEGER DEFAULT 0,
                total_earnings DECIMAL(12,2) DEFAULT 0,
                is_suspended BOOLEAN DEFAULT FALSE,
                suspension_reason VARCHAR(255),
                suspended_at TIMESTAMP,
                suspended_until TIMESTAMP,
                daily_releases INTEGER DEFAULT 0,
                daily_release_date VARCHAR(20),
                profile_photo TEXT,
                joined_at TIMESTAMP NOT NULL,
                last_login TIMESTAMP,
                session_token VARCHAR(255)
            )
        ''')
        
        # Tasks table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS tasks (
                id SERIAL PRIMARY KEY,
                title VARCHAR(255) NOT NULL,
                description TEXT,
                category VARCHAR(50),
                location_lat DECIMAL(10,8),
                location_lng DECIMAL(11,8),
                location_address TEXT,
                price DECIMAL(10,2) NOT NULL,
                service_charge DECIMAL(10,2) DEFAULT 0,
                posted_by VARCHAR(50) NOT NULL REFERENCES users(id),
                posted_at TIMESTAMP NOT NULL,
                expires_at TIMESTAMP,
                accepted_by VARCHAR(50) REFERENCES users(id),
                accepted_at TIMESTAMP,
                completed_at TIMESTAMP,
                status VARCHAR(50) DEFAULT 'active'
            )
        ''')
        
        # Password resets table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS password_resets (
                id SERIAL PRIMARY KEY,
                user_id VARCHAR(50) NOT NULL REFERENCES users(id),
                token VARCHAR(255) NOT NULL,
                otp VARCHAR(10) NOT NULL,
                created_at TIMESTAMP NOT NULL,
                expires_at TIMESTAMP NOT NULL,
                used BOOLEAN DEFAULT FALSE,
                otp_verified BOOLEAN DEFAULT FALSE
            )
        ''')
        
        # Payments table (for Razorpay)
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS payments (
                id SERIAL PRIMARY KEY,
                task_id INTEGER REFERENCES tasks(id),
                poster_id VARCHAR(50) REFERENCES users(id),
                helper_id VARCHAR(50) REFERENCES users(id),
                razorpay_order_id VARCHAR(255),
                razorpay_payment_id VARCHAR(255),
                razorpay_signature VARCHAR(255),
                amount DECIMAL(10,2) NOT NULL,
                platform_fee DECIMAL(10,2),
                currency VARCHAR(10) DEFAULT 'INR',
                status VARCHAR(20) DEFAULT 'pending',
                created_at TIMESTAMP NOT NULL,
                verified_at TIMESTAMP,
                paid_at TIMESTAMP
            )
        ''')
        
        # Location tracking table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS location_tracking (
                id SERIAL PRIMARY KEY,
                task_id INTEGER NOT NULL REFERENCES tasks(id),
                user_id VARCHAR(50) NOT NULL REFERENCES users(id),
                user_type VARCHAR(20) NOT NULL,
                latitude DECIMAL(10,8) NOT NULL,
                longitude DECIMAL(11,8) NOT NULL,
                accuracy DECIMAL(10,2),
                heading DECIMAL(5,2),
                speed DECIMAL(6,2),
                recorded_at TIMESTAMP NOT NULL,
                is_active BOOLEAN DEFAULT TRUE
            )
        ''')
        
        # Create index for faster location queries
        cursor.execute('''
            CREATE INDEX IF NOT EXISTS idx_location_task 
            ON location_tracking(task_id, user_id, recorded_at DESC)
        ''')
        
        # Wallet table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS wallets (
                id SERIAL PRIMARY KEY,
                user_id VARCHAR(50) UNIQUE NOT NULL REFERENCES users(id),
                balance DECIMAL(12,2) DEFAULT 0,
                total_added DECIMAL(12,2) DEFAULT 0,
                total_spent DECIMAL(12,2) DEFAULT 0,
                total_earned DECIMAL(12,2) DEFAULT 0,
                total_cashback DECIMAL(12,2) DEFAULT 0,
                created_at TIMESTAMP NOT NULL,
                updated_at TIMESTAMP
            )
        ''')
        
        # Wallet transactions table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS wallet_transactions (
                id SERIAL PRIMARY KEY,
                wallet_id INTEGER NOT NULL REFERENCES wallets(id),
                user_id VARCHAR(50) NOT NULL REFERENCES users(id),
                type VARCHAR(30) NOT NULL,
                amount DECIMAL(10,2) NOT NULL,
                balance_after DECIMAL(12,2) NOT NULL,
                description TEXT,
                reference_id VARCHAR(100),
                task_id INTEGER REFERENCES tasks(id),
                status VARCHAR(20) DEFAULT 'completed',
                created_at TIMESTAMP NOT NULL
            )
        ''')
        
        # Referrals table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS referrals (
                id SERIAL PRIMARY KEY,
                referrer_id VARCHAR(50) NOT NULL REFERENCES users(id),
                referred_id VARCHAR(50) NOT NULL REFERENCES users(id),
                referral_code VARCHAR(20) NOT NULL,
                reward_amount DECIMAL(10,2) DEFAULT 50,
                referrer_rewarded BOOLEAN DEFAULT FALSE,
                referred_rewarded BOOLEAN DEFAULT FALSE,
                created_at TIMESTAMP NOT NULL
            )
        ''')
        
        # Chat messages table (group chat per task)
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS chat_messages (
                id SERIAL PRIMARY KEY,
                task_id INTEGER NOT NULL,
                user_id VARCHAR(50) NOT NULL,
                user_name VARCHAR(255),
                message TEXT NOT NULL,
                timestamp TIMESTAMP NOT NULL,
                FOREIGN KEY (task_id) REFERENCES tasks(id),
                FOREIGN KEY (user_id) REFERENCES users(id)
            )
        ''')
        
        # Task proofs table (photo proof)
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS task_proofs (
                id SERIAL PRIMARY KEY,
                task_id INTEGER NOT NULL REFERENCES tasks(id),
                user_id VARCHAR(50) NOT NULL REFERENCES users(id),
                proof_type VARCHAR(30) NOT NULL,
                image_url TEXT,
                otp_code VARCHAR(6),
                otp_verified BOOLEAN DEFAULT FALSE,
                notes TEXT,
                created_at TIMESTAMP NOT NULL
            )
        ''')
        
        # Helper ratings table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS helper_ratings (
                id SERIAL PRIMARY KEY,
                task_id INTEGER NOT NULL REFERENCES tasks(id),
                rater_id VARCHAR(50) NOT NULL REFERENCES users(id),
                rated_id VARCHAR(50) NOT NULL REFERENCES users(id),
                rating INTEGER NOT NULL CHECK (rating >= 1 AND rating <= 5),
                review TEXT,
                task_title TEXT,
                punctuality INTEGER,
                communication INTEGER,
                quality INTEGER,
                created_at TIMESTAMP NOT NULL
            )
        ''')
        
        # SOS alerts table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS sos_alerts (
                id SERIAL PRIMARY KEY,
                user_id VARCHAR(50) NOT NULL REFERENCES users(id),
                task_id INTEGER REFERENCES tasks(id),
                latitude DECIMAL(10,8),
                longitude DECIMAL(11,8),
                alert_type VARCHAR(30) DEFAULT 'emergency',
                status VARCHAR(20) DEFAULT 'active',
                resolved_at TIMESTAMP,
                created_at TIMESTAMP NOT NULL
            )
        ''')
        
        # Scheduled tasks table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS scheduled_tasks (
                id SERIAL PRIMARY KEY,
                user_id VARCHAR(50) NOT NULL REFERENCES users(id),
                task_template TEXT NOT NULL,
                schedule_type VARCHAR(20) NOT NULL,
                schedule_time TIME,
                schedule_days VARCHAR(50),
                next_run TIMESTAMP,
                last_run TIMESTAMP,
                is_active BOOLEAN DEFAULT TRUE,
                created_at TIMESTAMP NOT NULL
            )
        ''')
        
        # Withdrawal requests table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS withdrawal_requests (
                id SERIAL PRIMARY KEY,
                user_id VARCHAR(50) NOT NULL REFERENCES users(id),
                amount DECIMAL(10,2) NOT NULL,
                bank_name VARCHAR(100) NOT NULL,
                account_holder_name VARCHAR(100) NOT NULL,
                account_number VARCHAR(50) NOT NULL,
                ifsc_code VARCHAR(20) NOT NULL,
                status VARCHAR(20) DEFAULT 'pending',
                transaction_id VARCHAR(100),
                rejection_reason TEXT,
                requested_at TIMESTAMP NOT NULL,
                processed_at TIMESTAMP,
                created_at TIMESTAMP NOT NULL,
                updated_at TIMESTAMP
            )
        ''')
        
        # Notifications table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS notifications (
                id SERIAL PRIMARY KEY,
                user_id VARCHAR(50) NOT NULL REFERENCES users(id),
                task_id INTEGER REFERENCES tasks(id),
                notification_type VARCHAR(50) NOT NULL,
                title VARCHAR(255) NOT NULL,
                message TEXT,
                status VARCHAR(20) DEFAULT 'unread',
                data TEXT,
                created_at TIMESTAMP NOT NULL,
                read_at TIMESTAMP
            )
        ''')
        
        # Create index for faster notification queries
        cursor.execute('''
            CREATE INDEX IF NOT EXISTS idx_notifications_user_status 
            ON notifications(user_id, status)
        ''')
        
        # Platform settlements table - tracks payouts to company bank account
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS platform_settlements (
                id SERIAL PRIMARY KEY,
                settlement_date DATE NOT NULL,
                period_start TIMESTAMP NOT NULL,
                period_end TIMESTAMP NOT NULL,
                total_income DECIMAL(12,2) NOT NULL,
                helper_commission DECIMAL(12,2) NOT NULL,
                poster_fees DECIMAL(12,2) NOT NULL,
                amount_settled DECIMAL(12,2) NOT NULL,
                razorpay_payout_id VARCHAR(255),
                status VARCHAR(20) DEFAULT 'pending',
                bank_account_last4 VARCHAR(4),
                notes TEXT,
                processed_at TIMESTAMP,
                created_at TIMESTAMP NOT NULL,
                updated_at TIMESTAMP
            )
        ''')
        
        # Company bank details table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS company_bank_details (
                id SERIAL PRIMARY KEY,
                account_number VARCHAR(50) NOT NULL,
                ifsc_code VARCHAR(20) NOT NULL,
                account_holder_name VARCHAR(100),
                bank_name VARCHAR(100),
                is_active BOOLEAN DEFAULT TRUE,
                updated_at TIMESTAMP NOT NULL,
                created_at TIMESTAMP NOT NULL
            )
        ''')
        
        # Contact messages table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS contact_messages (
                id SERIAL PRIMARY KEY,
                name VARCHAR(255) NOT NULL,
                email VARCHAR(255) NOT NULL,
                subject VARCHAR(100) NOT NULL,
                message TEXT NOT NULL,
                user_id VARCHAR(50),
                status VARCHAR(20) DEFAULT 'new',
                created_at TIMESTAMP NOT NULL
            )
        ''')

        # Feedback / reviews table (from /feedback.html submissions)
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS feedback (
                id SERIAL PRIMARY KEY,
                rating INTEGER NOT NULL,
                role VARCHAR(40),
                name VARCHAR(120) NOT NULL,
                city VARCHAR(80),
                email VARCHAR(200) NOT NULL,
                topic VARCHAR(60),
                message TEXT NOT NULL,
                consent_public BOOLEAN DEFAULT FALSE,
                user_id VARCHAR(50),
                ip_address VARCHAR(64),
                user_agent VARCHAR(255),
                status VARCHAR(20) DEFAULT 'pending',
                created_at TIMESTAMP NOT NULL
            )
        ''')
        
        # Admin audit log table - tracks all admin actions
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS admin_audit_log (
                id SERIAL PRIMARY KEY,
                admin_id VARCHAR(50) NOT NULL,
                action VARCHAR(50) NOT NULL,
                resource_type VARCHAR(50) NOT NULL,
                resource_id VARCHAR(50),
                details TEXT,
                ip_address VARCHAR(45),
                created_at TIMESTAMP NOT NULL
            )
        ''')

        cursor.execute('''
            CREATE TABLE IF NOT EXISTS disputes (
                id SERIAL PRIMARY KEY,
                task_id INTEGER NOT NULL REFERENCES tasks(id),
                filed_by VARCHAR(50) NOT NULL REFERENCES users(id),
                reason VARCHAR(200) NOT NULL,
                details TEXT,
                status VARCHAR(20) DEFAULT 'open',
                resolution TEXT,
                resolved_by VARCHAR(50),
                resolved_at TIMESTAMP,
                created_at TIMESTAMP NOT NULL
            )
        ''')

        cursor.execute('''
            CREATE TABLE IF NOT EXISTS bookmarks (
                id SERIAL PRIMARY KEY,
                user_id VARCHAR(50) NOT NULL REFERENCES users(id),
                task_id INTEGER NOT NULL REFERENCES tasks(id),
                created_at TIMESTAMP NOT NULL,
                UNIQUE(user_id, task_id)
            )
        ''')

        # User reports table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS user_reports (
                id SERIAL PRIMARY KEY,
                reporter_id VARCHAR(50) NOT NULL REFERENCES users(id),
                reported_id VARCHAR(50) NOT NULL REFERENCES users(id),
                reason VARCHAR(50) NOT NULL,
                details TEXT,
                task_id INTEGER REFERENCES tasks(id),
                status VARCHAR(20) DEFAULT 'pending',
                admin_notes TEXT,
                resolved_by VARCHAR(50),
                resolved_at TIMESTAMP,
                created_at TIMESTAMP NOT NULL
            )
        ''')

        # User blocks table
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS user_blocks (
                id SERIAL PRIMARY KEY,
                blocker_id VARCHAR(50) NOT NULL REFERENCES users(id),
                blocked_id VARCHAR(50) NOT NULL REFERENCES users(id),
                created_at TIMESTAMP NOT NULL,
                UNIQUE(blocker_id, blocked_id)
            )
        ''')

        # Task categories table (admin-managed)
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS task_categories (
                id SERIAL PRIMARY KEY,
                slug VARCHAR(50) UNIQUE NOT NULL,
                name VARCHAR(100) NOT NULL,
                icon VARCHAR(50) DEFAULT 'fas fa-tasks',
                service_charge_percent DECIMAL(5,2) DEFAULT 10.0,
                is_active BOOLEAN DEFAULT TRUE,
                sort_order INTEGER DEFAULT 0,
                created_at TIMESTAMP NOT NULL,
                updated_at TIMESTAMP
            )
        ''')
        
        # Push notification subscriptions
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS push_subscriptions (
                id SERIAL PRIMARY KEY,
                user_id VARCHAR(50) NOT NULL,
                subscription_json TEXT NOT NULL,
                created_at TIMESTAMP NOT NULL,
                UNIQUE(user_id)
            )
        ''')

        # Deleted accounts blocklist — prevents re-registration via Google or email
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS deleted_accounts (
                email VARCHAR(255) PRIMARY KEY,
                google_id VARCHAR(255),
                deleted_at TIMESTAMP DEFAULT NOW()
            )
        ''')
        cursor.execute('''
            CREATE INDEX IF NOT EXISTS idx_deleted_accounts_google_id
            ON deleted_accounts (google_id) WHERE google_id IS NOT NULL
        ''')

        # Separate role profiles under shared users auth identity
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS poster_profiles (
                user_id VARCHAR(50) PRIMARY KEY REFERENCES users(id),
                display_name VARCHAR(255),
                rating DECIMAL(3,2) DEFAULT 5.0,
                tasks_posted INTEGER DEFAULT 0,
                is_suspended BOOLEAN DEFAULT FALSE,
                suspension_reason VARCHAR(255),
                suspended_until TIMESTAMP,
                created_at TIMESTAMP NOT NULL DEFAULT NOW(),
                updated_at TIMESTAMP
            )
        ''')

        cursor.execute('''
            CREATE TABLE IF NOT EXISTS partner_profiles (
                user_id VARCHAR(50) PRIMARY KEY REFERENCES users(id),
                display_name VARCHAR(255),
                partner_types TEXT DEFAULT '["delivery"]',
                rating DECIMAL(3,2) DEFAULT 5.0,
                tasks_completed INTEGER DEFAULT 0,
                rank VARCHAR(30) DEFAULT 'New',
                is_suspended BOOLEAN DEFAULT FALSE,
                suspension_reason VARCHAR(255),
                suspended_until TIMESTAMP,
                created_at TIMESTAMP NOT NULL DEFAULT NOW(),
                updated_at TIMESTAMP
            )
        ''')

        # Vehicle verifications (unlocks delivery / grocery / shopping / moving)
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS partner_vehicles (
                id SERIAL PRIMARY KEY,
                partner_id VARCHAR(50) NOT NULL REFERENCES users(id),
                vehicle_type VARCHAR(80) NOT NULL,
                vehicle_category VARCHAR(30) NOT NULL,
                dl_number VARCHAR(50) NOT NULL,
                rc_number VARCHAR(50) NOT NULL,
                dl_image TEXT,
                rc_image TEXT,
                notes TEXT,
                status VARCHAR(20) DEFAULT 'pending',
                reject_reason TEXT,
                rejected_at TIMESTAMP,
                verified_by VARCHAR(50),
                verified_at TIMESTAMP,
                created_at TIMESTAMP NOT NULL DEFAULT NOW(),
                updated_at TIMESTAMP
            )
        ''')
        cursor.execute('''
            CREATE INDEX IF NOT EXISTS idx_partner_vehicles_partner
            ON partner_vehicles(partner_id, status)
        ''')

        # Per-skill physical verification (each Home & Repair skill verified individually)
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS partner_skill_verifications (
                id SERIAL PRIMARY KEY,
                partner_id VARCHAR(50) NOT NULL REFERENCES users(id),
                category_slug VARCHAR(50) NOT NULL,
                skill_slug VARCHAR(60) NOT NULL,
                skill_label VARCHAR(100),
                status VARCHAR(20) DEFAULT 'pending',
                reject_reason TEXT,
                notes TEXT,
                verified_by VARCHAR(50),
                verified_at TIMESTAMP,
                created_at TIMESTAMP NOT NULL DEFAULT NOW(),
                updated_at TIMESTAMP,
                UNIQUE(partner_id, skill_slug)
            )
        ''')
        cursor.execute('''
            CREATE INDEX IF NOT EXISTS idx_partner_skills_partner
            ON partner_skill_verifications(partner_id, status)
        ''')

        # Partner stores (grocery, supermarket, clothing, etc.)
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS partner_stores (
                id SERIAL PRIMARY KEY,
                owner_partner_id VARCHAR(50) NOT NULL REFERENCES users(id),
                store_name VARCHAR(255) NOT NULL,
                category VARCHAR(50) NOT NULL,
                address TEXT NOT NULL,
                lat DECIMAL(10,8) NOT NULL,
                lng DECIMAL(11,8) NOT NULL,
                open_time VARCHAR(20) DEFAULT '08:00',
                close_time VARCHAR(20) DEFAULT '22:00',
                is_open BOOLEAN DEFAULT TRUE,
                is_verified BOOLEAN DEFAULT FALSE,
                kyc_doc_url TEXT,
                reliability_score DECIMAL(5,2) DEFAULT 80.0,
                consecutive_accepts INTEGER DEFAULT 0,
                accepted_count INTEGER DEFAULT 0,
                rejected_count INTEGER DEFAULT 0,
                timeout_count INTEGER DEFAULT 0,
                rating DECIMAL(3,2) DEFAULT 4.8,
                created_at TIMESTAMP NOT NULL DEFAULT NOW(),
                updated_at TIMESTAMP
            )
        ''')
        cursor.execute('''
            CREATE INDEX IF NOT EXISTS idx_partner_stores_geo
            ON partner_stores(is_verified, is_open, category, lat, lng)
        ''')

        # Master catalog template for quick store onboarding
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS master_products (
                id SERIAL PRIMARY KEY,
                category VARCHAR(50) NOT NULL,
                name VARCHAR(255) NOT NULL,
                unit VARCHAR(50) NOT NULL,
                default_price DECIMAL(10,2) NOT NULL,
                default_image_url TEXT,
                is_active BOOLEAN DEFAULT TRUE
            )
        ''')

        # Store-specific inventory & pricing
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS store_products (
                id SERIAL PRIMARY KEY,
                store_id INTEGER NOT NULL REFERENCES partner_stores(id) ON DELETE CASCADE,
                master_product_id INTEGER REFERENCES master_products(id),
                name VARCHAR(255) NOT NULL,
                category VARCHAR(50) NOT NULL,
                unit VARCHAR(50) NOT NULL,
                price DECIMAL(10,2) NOT NULL,
                in_stock BOOLEAN DEFAULT TRUE,
                image_url TEXT,
                created_at TIMESTAMP NOT NULL DEFAULT NOW(),
                updated_at TIMESTAMP
            )
        ''')
        cursor.execute('''
            CREATE INDEX IF NOT EXISTS idx_store_products_store
            ON store_products(store_id, in_stock)
        ''')

        # Store orders with 120s alarm offer & 4-digit pickup OTP
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS store_orders (
                id SERIAL PRIMARY KEY,
                task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
                store_id INTEGER NOT NULL REFERENCES partner_stores(id),
                items_json TEXT NOT NULL,
                items_total DECIMAL(10,2) NOT NULL,
                pickup_otp VARCHAR(6),
                status VARCHAR(40) NOT NULL DEFAULT 'pending_store_acceptance',
                offer_expires_at TIMESTAMP,
                fallback_attempt INTEGER DEFAULT 0,
                tried_store_ids_json TEXT DEFAULT '[]',
                accepted_at TIMESTAMP,
                packed_at TIMESTAMP,
                reached_store_at TIMESTAMP,
                otp_verified_at TIMESTAMP,
                picked_up_at TIMESTAMP,
                created_at TIMESTAMP NOT NULL DEFAULT NOW(),
                updated_at TIMESTAMP
            )
        ''')
        cursor.execute('''
            ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS packed_at TIMESTAMP
        ''')
        cursor.execute('''
            ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS reached_store_at TIMESTAMP
        ''')
        cursor.execute('''
            ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS otp_verified_at TIMESTAMP
        ''')
        cursor.execute('''
            CREATE INDEX IF NOT EXISTS idx_store_orders_store_status
            ON store_orders(store_id, status, offer_expires_at)
        ''')

        # Track unserved 5 km searches for merchant expansion
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS unserved_store_searches (
                id SERIAL PRIMARY KEY,
                user_id VARCHAR(50),
                lat DECIMAL(10,8) NOT NULL,
                lng DECIMAL(11,8) NOT NULL,
                category VARCHAR(50),
                created_at TIMESTAMP NOT NULL DEFAULT NOW()
            )
        ''')

        # Two-stage prepaid escrow ledger
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS task_escrow (
                id SERIAL PRIMARY KEY,
                task_id INTEGER UNIQUE NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
                poster_id VARCHAR(50) NOT NULL REFERENCES users(id),
                store_id INTEGER REFERENCES partner_stores(id),
                partner_id VARCHAR(50) REFERENCES users(id),
                razorpay_order_id VARCHAR(255),
                razorpay_payment_id VARCHAR(255),
                total_paid DECIMAL(10,2) NOT NULL,
                items_amount DECIMAL(10,2) DEFAULT 0,
                delivery_fee DECIMAL(10,2) DEFAULT 0,
                poster_platform_fee DECIMAL(10,2) DEFAULT 0,
                partner_commission_pct DECIMAL(5,2) DEFAULT 12.00,
                items_status VARCHAR(30) DEFAULT 'held',
                delivery_status VARCHAR(30) DEFAULT 'held',
                proof_uploaded_at TIMESTAMP,
                auto_release_at TIMESTAMP,
                disputed_at TIMESTAMP,
                dispute_reason TEXT,
                items_released_at TIMESTAMP,
                delivery_released_at TIMESTAMP,
                created_at TIMESTAMP NOT NULL DEFAULT NOW(),
                updated_at TIMESTAMP
            )
        ''')
        cursor.execute('''
            CREATE INDEX IF NOT EXISTS idx_task_escrow_autorelease
            ON task_escrow(delivery_status, auto_release_at)
            WHERE delivery_status = 'held' AND disputed_at IS NULL
        ''')
        
        # Commit CREATE TABLEs and ensure clean transaction state for ALTER TABLEs
        conn.commit()
        
        # Add referral_code to users
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS referral_code VARCHAR(20) UNIQUE
        ''')
        
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS referred_by VARCHAR(50)
        ''')
        
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS helper_level VARCHAR(20) DEFAULT 'bronze'
        ''')
        
        # Suspension timer columns (server-side suspension sync across devices)
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS suspended_until TIMESTAMP
        ''')
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS daily_releases INTEGER DEFAULT 0
        ''')
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS daily_release_date VARCHAR(20)
        ''')
        
        # Email verification column
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS email_verified BOOLEAN DEFAULT FALSE
        ''')

        # Google OAuth columns
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS google_id VARCHAR(255) UNIQUE
        ''')
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS auth_provider VARCHAR(20) DEFAULT 'email'
        ''')

        # KYC columns
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS phone_verified BOOLEAN DEFAULT FALSE
        ''')
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS kyc_status VARCHAR(20) DEFAULT 'none'
        ''')
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS kyc_document_type VARCHAR(30)
        ''')
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS kyc_document_number VARCHAR(50)
        ''')
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS kyc_verified_at TIMESTAMP
        ''')
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS kyc_document_image TEXT
        ''')

        # Phone OTP table (separate from password_resets, with phone column)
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
        cursor.execute('''
            CREATE INDEX IF NOT EXISTS idx_phone_otps_user ON phone_otps(user_id, used, expires_at)
        ''')

        # Language preference
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS preferred_language VARCHAR(10) DEFAULT 'en'
        ''')

        # Banned column
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS is_banned BOOLEAN DEFAULT FALSE
        ''')

        # Admin flag column
        cursor.execute('''
            ALTER TABLE users ADD COLUMN IF NOT EXISTS is_admin BOOLEAN DEFAULT FALSE
        ''')
        # Grant admin to system user (id='1') if not already set
        cursor.execute("UPDATE users SET is_admin = TRUE WHERE id = '1' AND (is_admin IS NULL OR is_admin = FALSE)")
        
        # Ensure service_charge column exists in tasks table (migration)
        print("[DB] Adding service_charge column to tasks table if missing...")
        try:
            cursor.execute('''
                ALTER TABLE tasks ADD COLUMN IF NOT EXISTS service_charge DECIMAL(10,2) DEFAULT 0
            ''')
            print("[DB] ✅ service_charge column added or already exists")
        except Exception as e:
            print(f"[DB] ⚠️  Could not add service_charge column: {e}")
        
        # Ensure paid_at column exists (for tracking when task was paid)
        try:
            cursor.execute('''
                ALTER TABLE tasks ADD COLUMN IF NOT EXISTS paid_at TIMESTAMP
            ''')
            print("[DB] ✅ paid_at column added or already exists")
        except Exception as e:
            print(f"[DB] ⚠️  Could not add paid_at column: {e}")

        # Add lat/lng to push_subscriptions for geo-targeted notifications
        try:
            cursor.execute('''
                ALTER TABLE push_subscriptions ADD COLUMN IF NOT EXISTS lat DECIMAL(10,8)
            ''')
            cursor.execute('''
                ALTER TABLE push_subscriptions ADD COLUMN IF NOT EXISTS lng DECIMAL(11,8)
            ''')
            print("[DB] ✅ push_subscriptions lat/lng columns added or already exist")
        except Exception as e:
            print(f"[DB] ⚠️  Could not add lat/lng to push_subscriptions: {e}")

        # Ensure otp_verified column exists in password_resets (security migration)
        try:
            cursor.execute('''
                ALTER TABLE password_resets ADD COLUMN IF NOT EXISTS otp_verified BOOLEAN DEFAULT FALSE
            ''')
            print("[DB] \u2705 otp_verified column added or already exists in password_resets")
        except Exception as e:
            print(f"[DB] \u26a0\ufe0f  Could not add otp_verified to password_resets: {e}")

        # Add drop location columns for delivery/transport tasks
        try:
            cursor.execute('ALTER TABLE tasks ADD COLUMN IF NOT EXISTS drop_location_lat DECIMAL(10,8)')
            cursor.execute('ALTER TABLE tasks ADD COLUMN IF NOT EXISTS drop_location_lng DECIMAL(11,8)')
            cursor.execute('ALTER TABLE tasks ADD COLUMN IF NOT EXISTS drop_location_address TEXT')
            print("[DB] \u2705 drop_location columns added or already exist")
        except Exception as e:
            print(f"[DB] \u26a0\ufe0f  Could not add drop_location columns: {e}")

        # Ensure chat_messages columns exist and legacy constraints are dropped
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
                print(f"[DB] \u2705 {col_sql}")
            except Exception as e:
                print(f"[DB] \u26a0\ufe0f  {col_sql} error: {e}")
        
        # Commit base table creations before running idempotent per-statement migrations
        conn.commit()

        # Drop any legacy single-column UNIQUE constraints/indexes on wallets(user_id)
        # or push_subscriptions(user_id) regardless of PostgreSQL's auto-generated name.
        for _tbl in ('wallets', 'push_subscriptions'):
            try:
                cursor.execute(
                    """
                    SELECT con.conname
                    FROM pg_constraint con
                    JOIN pg_class rel ON rel.oid = con.conrelid
                    JOIN pg_namespace nsp ON nsp.oid = rel.relnamespace
                    WHERE nsp.nspname = 'public'
                      AND rel.relname = %s
                      AND con.contype = 'u'
                      AND array_length(con.conkey, 1) = 1
                      AND EXISTS (
                          SELECT 1 FROM pg_attribute att
                          WHERE att.attrelid = rel.oid
                            AND att.attnum = con.conkey[1]
                            AND att.attname = 'user_id'
                      )
                    """,
                    (_tbl,),
                )
                for _row in list(cursor.fetchall() or []):
                    _conname = _row[0] if not isinstance(_row, dict) else _row.get('conname')
                    if _conname:
                        cursor.execute(f'ALTER TABLE {_tbl} DROP CONSTRAINT IF EXISTS "{_conname}"')
                conn.commit()
            except Exception as _con_err:
                conn.rollback()
                print(f"[DB] ⚠️  Legacy constraint check skipped ({_tbl}): {_con_err}")

        # Role-scoped wallets, app-scoped push_subscriptions, payments type fix, and tasks store columns
        # Execute each statement in its own committed transaction so a non-fatal skip
        # never rolls back earlier schema migrations (e.g. wallets.wallet_role).
        for mig_sql in [
            "ALTER TABLE wallets ADD COLUMN IF NOT EXISTS wallet_role VARCHAR(20) NOT NULL DEFAULT 'poster'",
            "ALTER TABLE wallets DROP CONSTRAINT IF EXISTS wallets_user_id_key",
            "DROP INDEX IF EXISTS wallets_user_id_key",
            "CREATE UNIQUE INDEX IF NOT EXISTS idx_wallets_user_role ON wallets(user_id, wallet_role)",
            "ALTER TABLE push_subscriptions ADD COLUMN IF NOT EXISTS app_type VARCHAR(20) NOT NULL DEFAULT 'poster'",
            "ALTER TABLE push_subscriptions ADD COLUMN IF NOT EXISTS fcm_token TEXT",
            "ALTER TABLE push_subscriptions DROP CONSTRAINT IF EXISTS push_subscriptions_user_id_key",
            "DROP INDEX IF EXISTS push_subscriptions_user_id_key",
            "CREATE UNIQUE INDEX IF NOT EXISTS idx_push_subs_user_app ON push_subscriptions(user_id, app_type)",
            "ALTER TABLE payments ADD COLUMN IF NOT EXISTS poster_id VARCHAR(50)",
            "ALTER TABLE payments ADD COLUMN IF NOT EXISTS helper_id VARCHAR(50)",
            "ALTER TABLE payments ALTER COLUMN poster_id TYPE VARCHAR(50) USING poster_id::text",
            "ALTER TABLE payments ALTER COLUMN helper_id TYPE VARCHAR(50) USING helper_id::text",
            "ALTER TABLE tasks ALTER COLUMN status TYPE VARCHAR(50)",
            "ALTER TABLE payments ALTER COLUMN status TYPE VARCHAR(50)",
            "ALTER TABLE tasks ADD COLUMN IF NOT EXISTS store_id INTEGER",
            "ALTER TABLE tasks ADD COLUMN IF NOT EXISTS order_type VARCHAR(30) DEFAULT 'standard'",
            "ALTER TABLE tasks ADD COLUMN IF NOT EXISTS is_prepaid BOOLEAN DEFAULT FALSE",
            "ALTER TABLE tasks ADD COLUMN IF NOT EXISTS partner_id VARCHAR(50)",
            "ALTER TABLE tasks ADD COLUMN IF NOT EXISTS verified_at TIMESTAMP",
            "ALTER TABLE tasks ADD COLUMN IF NOT EXISTS payment_released_at TIMESTAMP",
            # Partner Onboarding & Category Profile Columns
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS partner_category VARCHAR(30)",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS partner_subcategory VARCHAR(80)",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS partner_onboarding_status VARCHAR(30) DEFAULT 'none'",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS partner_onboarding_notes TEXT",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS partner_onboarding_submitted_at TIMESTAMP",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS partner_live_photo TEXT",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS partner_address TEXT",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS partner_pincode VARCHAR(20)",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS location_tracking_consent BOOLEAN DEFAULT FALSE",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS kyc_live_selfie TEXT",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS aadhaar_number VARCHAR(20)",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS aadhaar_front_image TEXT",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS aadhaar_back_image TEXT",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS pan_number VARCHAR(20)",
            "ALTER TABLE users ADD COLUMN IF NOT EXISTS pan_front_image TEXT",
            # Store Partner GST, Owner, Pincode & Store+Owner Proof Photo
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS owner_name VARCHAR(255)",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS pincode VARCHAR(20)",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS gst_enabled BOOLEAN DEFAULT FALSE",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS gst_number VARCHAR(30)",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS gst_rate DECIMAL(5,2) DEFAULT 0",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS store_owner_photo TEXT",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS reject_reason TEXT",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS reliability_score DECIMAL(5,2) DEFAULT 80.0",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS consecutive_accepts INTEGER DEFAULT 0",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS accepted_count INTEGER DEFAULT 0",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS rejected_count INTEGER DEFAULT 0",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS timeout_count INTEGER DEFAULT 0",
            "ALTER TABLE partner_stores ADD COLUMN IF NOT EXISTS rating DECIMAL(3,2) DEFAULT 4.8",
            "ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS pickup_otp VARCHAR(6)",
            "ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS fallback_attempt INTEGER DEFAULT 0",
            "ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS tried_store_ids_json TEXT DEFAULT '[]'",
            "ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS accepted_at TIMESTAMP",
            "ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS packed_at TIMESTAMP",
            "ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS reached_store_at TIMESTAMP",
            "ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS otp_verified_at TIMESTAMP",
            "ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS picked_up_at TIMESTAMP",
            "ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS stop_sequence INTEGER DEFAULT 1",
            "ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS items_escrow_status VARCHAR(30) DEFAULT 'held'",
            "ALTER TABLE tasks ADD COLUMN IF NOT EXISTS extra_stop_fee DECIMAL(10,2) DEFAULT 0",
            "ALTER TABLE tasks ADD COLUMN IF NOT EXISTS multi_store_route_km DECIMAL(10,2) DEFAULT 0",
            # Indian Motor Vehicles Act (1988) & CMVR (1989) Fields on partner_vehicles
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS full_name VARCHAR(255)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS phone VARCHAR(30)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS email VARCHAR(255)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS address TEXT",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS live_photo TEXT",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS vehicle_reg_number VARCHAR(40)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS dl_expiry VARCHAR(30)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS rc_expiry VARCHAR(30)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS insurance_number VARCHAR(80)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS insurance_expiry VARCHAR(30)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS insurance_image TEXT",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS puc_number VARCHAR(80)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS puc_expiry VARCHAR(30)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS puc_image TEXT",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS permit_number VARCHAR(80)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS permit_image TEXT",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS fitness_number VARCHAR(80)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS fitness_image TEXT",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS location_consent BOOLEAN DEFAULT FALSE",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS aadhaar_number VARCHAR(20)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS aadhaar_front_image TEXT",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS aadhaar_back_image TEXT",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS pan_number VARCHAR(20)",
            "ALTER TABLE partner_vehicles ADD COLUMN IF NOT EXISTS pan_front_image TEXT",
            # Physical Onboarding Live Photo, ID Docs & OCR Scan Metadata
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS live_photo TEXT",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS email VARCHAR(255)",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS pincode VARCHAR(20)",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS doc_front_image TEXT",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS doc_back_image TEXT",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS aadhaar_number VARCHAR(20)",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS aadhaar_front_image TEXT",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS aadhaar_back_image TEXT",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS pan_number VARCHAR(20)",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS pan_front_image TEXT",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS partner_category VARCHAR(30)",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS ocr_status VARCHAR(40)",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS ocr_detected_type VARCHAR(40)",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS ocr_detected_number VARCHAR(100)",
            "ALTER TABLE physical_onboarding_requests ADD COLUMN IF NOT EXISTS ocr_flag_reason TEXT",
            "ALTER TABLE physical_onboarding_requests ALTER COLUMN alternative_phone DROP NOT NULL",
        ]:
            try:
                cursor.execute(mig_sql)
                conn.commit()
            except Exception as e:
                conn.rollback()
                print(f"[DB] ⚠️  Migration skipped ({mig_sql[:45]}...): {e}")

        # Seed comprehensive master_products catalog (insert missing items even on existing DBs)
        try:
            seed_items = [
                # Grocery / Kirana
                ('grocery', 'Aashirvaad Whole Wheat Atta', '5 kg', 310.0),
                ('grocery', 'India Gate Basmati Rice', '1 kg', 135.0),
                ('grocery', 'Kolam Steam Rice', '5 kg', 360.0),
                ('grocery', 'Toor Dal (Arhar)', '1 kg', 155.0),
                ('grocery', 'Moong Dal (Yellow)', '1 kg', 145.0),
                ('grocery', 'Chana Dal', '1 kg', 105.0),
                ('grocery', 'Masoor Dal', '1 kg', 120.0),
                ('grocery', 'Besan (Gram Flour)', '500 g', 58.0),
                ('grocery', 'Poha (Flattened Rice)', '500 g', 42.0),
                ('grocery', 'Sooji / Rava', '500 g', 38.0),
                ('grocery', 'Fortune Sunlite Refined Sunflower Oil', '1 L', 165.0),
                ('grocery', 'Saffola Gold Cooking Oil', '1 L', 195.0),
                ('grocery', 'Mustard Oil (Kachi Ghani)', '1 L', 175.0),
                ('grocery', 'Tata Salt Iodized', '1 kg', 32.0),
                ('grocery', 'Refined White Sugar', '1 kg', 48.0),
                ('grocery', 'Organic Jaggery (Gud)', '500 g', 55.0),
                ('grocery', 'Turmeric & Chilli Spice Combo', '200 g', 95.0),
                ('grocery', 'Garam Masala Powder', '100 g', 85.0),
                ('grocery', 'Amul Taaza Toned Milk', '500 ml', 29.0),
                ('grocery', 'Amul Butter', '100 g', 66.0),
                ('grocery', 'Pure Cow Ghee', '500 ml', 335.0),
                ('grocery', 'Fresh Malai Paneer', '200 g', 95.0),
                ('grocery', 'Fresh Farm Tomatoes', '1 kg', 45.0),
                ('grocery', 'Fresh Red Onions', '1 kg', 40.0),
                ('grocery', 'Fresh Potatoes', '1 kg', 35.0),
                ('grocery', 'Fresh Bananas (Robusta)', '6 pcs', 42.0),
                ('grocery', 'Aashirvaad Whole Wheat Atta', '10 kg', 610.0),
                ('grocery', 'Pillsbury Chakki Fresh Atta', '5 kg', 295.0),
                ('grocery', 'Maida (Refined Wheat Flour)', '500 g', 34.0),
                ('grocery', 'Sabudana (Sago)', '500 g', 65.0),
                ('grocery', 'Daliya (Broken Wheat)', '500 g', 45.0),
                ('grocery', 'India Gate Basmati Rice', '5 kg', 625.0),
                ('grocery', 'Urad Dal (Split / Gota)', '1 kg', 155.0),
                ('grocery', 'Rajma (Red Kidney Beans)', '500 g', 85.0),
                ('grocery', 'Kabuli Chana (Chickpeas)', '500 g', 90.0),
                ('grocery', 'Peanuts (Shengdana)', '500 g', 85.0),
                ('grocery', 'Groundnut Oil (Filtered)', '1 L', 210.0),
                ('grocery', 'Tata Rock Salt (Sendha Namak)', '500 g', 45.0),
                ('grocery', 'Everest Haldi (Turmeric Powder)', '100 g', 40.0),
                ('grocery', 'Everest Tikhalal Chilli Powder', '100 g', 60.0),
                ('grocery', 'Everest Coriander (Dhaniya) Powder', '100 g', 42.0),
                ('grocery', 'Everest Kitchen King Masala', '100 g', 90.0),
                ('grocery', 'Jeera (Cumin Seeds)', '100 g', 65.0),
                ('grocery', 'Rai (Mustard Seeds)', '100 g', 25.0),
                ('grocery', 'Hing (Asafoetida)', '50 g', 95.0),
                ('grocery', 'Whole Black Pepper (Kali Mirch)', '100 g', 110.0),
                ('grocery', 'Green Cardamom (Elaichi)', '50 g', 145.0),
                ('grocery', 'Dry Red Chillies', '100 g', 45.0),
                ('grocery', 'Tamarind (Imli Seedless)', '200 g', 48.0),
                ('grocery', 'Brown Bread Loaf', '400 g', 50.0),
                ('grocery', 'White Sandwich Bread', '400 g', 45.0),
                ('grocery', 'Amul Gold Full Cream Milk', '1 L', 68.0),
                ('grocery', 'Amul Masti Dahi (Curd)', '400 g', 35.0),
                ('grocery', 'Farm Fresh Eggs', '6 pcs', 48.0),
                ('grocery', 'Farm Fresh Eggs (Tray)', '12 pcs', 92.0),
                ('grocery', 'Tata Tea Gold', '250 g', 175.0),
                ('grocery', 'Red Label Leaf Tea', '250 g', 150.0),
                ('grocery', 'Nescafe Classic Instant Coffee', '50 g', 195.0),
                ('grocery', 'Bournvita Health Drink', '500 g', 265.0),
                ('grocery', 'Maggi 2-Minute Masala Noodles', '4 pcs (280 g)', 56.0),
                ('grocery', 'Kissan Fresh Tomato Ketchup', '500 g', 120.0),
                ('grocery', 'Parle-G Original Gluco Biscuits', '250 g', 25.0),
                ('grocery', 'Britannia Good Day Cashew Cookies', '200 g', 40.0),
                ('grocery', 'Britannia Marie Gold Biscuits', '250 g', 35.0),
                ('grocery', 'Haldiram Bhujia Sev', '200 g', 55.0),
                ('grocery', 'Lays Classic Salted Chips', '50 g', 20.0),
                ('grocery', 'Quaker Oats', '400 g', 95.0),
                ('grocery', 'Kelloggs Corn Flakes', '250 g', 110.0),
                ('grocery', 'Almonds (Badam)', '250 g', 235.0),
                ('grocery', 'Cashews (Kaju)', '250 g', 260.0),
                ('grocery', 'Raisins (Kishmish)', '250 g', 95.0),
                ('grocery', 'Colgate Strong Teeth Toothpaste', '200 g', 135.0),
                ('grocery', 'Dettol Antiseptic Bath Soap', '4 pcs (125 g)', 165.0),
                ('grocery', 'Dove Cream Beauty Bathing Bar', '3 pcs (100 g)', 180.0),
                ('grocery', 'Clinic Plus Strong & Long Shampoo', '175 ml', 125.0),
                ('grocery', 'Parachute Pure Coconut Hair Oil', '200 ml', 140.0),
                ('grocery', 'Surf Excel Easy Wash Detergent', '1 kg', 140.0),
                ('grocery', 'Tide Plus Detergent Powder', '1 kg', 130.0),
                ('grocery', 'Vim Dishwash Gel', '500 ml', 120.0),
                ('grocery', 'Vim Dishwash Bar', '300 g', 30.0),
                ('grocery', 'Harpic Power Plus Toilet Cleaner', '500 ml', 115.0),
                ('grocery', 'Lizol Disinfectant Surface Cleaner', '500 ml', 125.0),
                ('grocery', 'Good Knight Gold Flash Refill', '45 ml', 82.0),
                ('grocery', 'Matchbox Pack (Mangaldeep / Aim)', '10 pcs', 20.0),
                ('grocery', 'Agarbatti / Incense Sticks', '1 pack', 35.0),
                ('grocery', 'Bisleri Mineral Water', '1 L', 20.0),
                ('grocery', 'Coca-Cola / Thums Up Soft Drink', '750 ml', 40.0),
                ('grocery', 'Real Mixed Fruit Juice', '1 L', 125.0),
                # Vegetable & Fruit Shop
                ('vegetable_shop', 'Fresh Farm Tomatoes', '1 kg', 45.0),
                ('vegetable_shop', 'Fresh Red Onions', '1 kg', 40.0),
                ('vegetable_shop', 'Fresh Potatoes', '1 kg', 35.0),
                ('vegetable_shop', 'Fresh Spinach (Palak)', '1 bunch', 25.0),
                ('vegetable_shop', 'Fresh Coriander & Chilli Combo', '150 g', 20.0),
                ('vegetable_shop', 'Fresh Bhindi (Okra)', '500 g', 38.0),
                ('vegetable_shop', 'Fresh Bananas (Robusta)', '6 pcs', 42.0),
                ('vegetable_shop', 'Shimla Apples', '1 kg', 160.0),
                ('vegetable_shop', 'Fresh Pomegranate (Anar)', '1 kg', 180.0),
                ('vegetable_shop', 'Nagpur Oranges', '1 kg', 110.0),
                ('vegetable_shop', 'Fresh Carrot (Gajar)', '500 g', 35.0),
                ('vegetable_shop', 'Fresh Cauliflower (Phool Gobhi)', '1 pc', 40.0),
                ('vegetable_shop', 'Fresh Cabbage (Patta Gobhi)', '1 pc', 35.0),
                ('vegetable_shop', 'Fresh Brinjal (Baingan)', '500 g', 35.0),
                ('vegetable_shop', 'Bottle Gourd (Lauki)', '1 pc', 40.0),
                ('vegetable_shop', 'Bitter Gourd (Karela)', '500 g', 45.0),
                ('vegetable_shop', 'Ridge Gourd (Turai)', '500 g', 40.0),
                ('vegetable_shop', 'Green Capsicum (Shimla Mirch)', '500 g', 50.0),
                ('vegetable_shop', 'Fresh Cucumber (Kheera)', '500 g', 30.0),
                ('vegetable_shop', 'Fresh Green Peas (Matar)', '500 g', 60.0),
                ('vegetable_shop', 'Fresh Beetroot', '500 g', 35.0),
                ('vegetable_shop', 'Fresh Ginger (Adrak)', '250 g', 45.0),
                ('vegetable_shop', 'Fresh Garlic (Lehsun)', '250 g', 65.0),
                ('vegetable_shop', 'Green Chillies (Hari Mirch)', '200 g', 25.0),
                ('vegetable_shop', 'Fresh Lemons (Nimbu)', '6 pcs', 30.0),
                ('vegetable_shop', 'Fresh Methi (Fenugreek)', '1 bunch', 25.0),
                ('vegetable_shop', 'Fresh Mint (Pudina)', '1 bunch', 15.0),
                ('vegetable_shop', 'Fresh Papaya', '1 pc', 60.0),
                ('vegetable_shop', 'Fresh Watermelon', '1 pc', 85.0),
                ('vegetable_shop', 'Fresh Guava (Peru)', '1 kg', 90.0),
                ('vegetable_shop', 'Fresh Green Grapes', '500 g', 75.0),
                # Dairy & Milk Parlour
                ('dairy', 'Full Cream Milk', '1 L', 68.0),
                ('dairy', 'Toned Milk', '500 ml', 29.0),
                ('dairy', 'Buffalo Fresh Milk', '1 L', 76.0),
                ('dairy', 'Fresh Malai Paneer', '200 g', 95.0),
                ('dairy', 'Fresh Curd (Dahi)', '400 g', 35.0),
                ('dairy', 'Salted Butter', '100 g', 66.0),
                ('dairy', 'Pure Cow Ghee', '500 ml', 335.0),
                ('dairy', 'Masala Chaas (Buttermilk)', '500 ml', 25.0),
                ('dairy', 'Sweet Lassi Cup', '200 ml', 30.0),
                ('dairy', 'Cheddar & Mozzarella Cheese', '200 g', 135.0),
                # Clothing & Shopping
                ('clothing', 'Men Cotton T-Shirt', '1 pc', 399.0),
                ('clothing', 'Men Formal Cotton Shirt', '1 pc', 799.0),
                ('clothing', 'Women Cotton Kurti', '1 pc', 599.0),
                ('clothing', 'Women Dupatta / Scarf', '1 pc', 299.0),
                ('clothing', 'Denim Jeans (Regular Fit)', '1 pc', 999.0),
                ('clothing', 'Track Pants / Joggers', '1 pc', 549.0),
                ('clothing', 'Kids Casual Wear Set', '1 set', 499.0),
                ('clothing', 'Winter Hoodie / Sweatshirt', '1 pc', 899.0),
                ('clothing', 'Cotton Socks (Pack of 3)', '3 pairs', 199.0),
                ('shopping', 'Men Cotton T-Shirt', '1 pc', 399.0),
                ('shopping', 'Women Cotton Kurti', '1 pc', 599.0),
                ('shopping', 'Denim Jeans (Regular Fit)', '1 pc', 999.0),
                ('shopping', 'Winter Hoodie / Sweatshirt', '1 pc', 899.0),
                # Garage & Vehicle Services (Service-only market rates)
                ('garage', 'Bike Engine Oil Change (Service)', '1 service', 149.0),
                ('garage', 'Bike General Servicing', '1 service', 399.0),
                ('garage', 'Bike Chain Cleaning & Lubrication', '1 service', 149.0),
                ('garage', 'Bike Brake Pad Replacement (Service)', '1 service', 199.0),
                ('garage', 'Bike Battery Jumpstart / Check', '1 service', 149.0),
                ('garage', 'Bike Clutch Cable & Tuning', '1 service', 149.0),
                ('garage', 'Scooty Engine & Gear Oil Change (Service)', '1 service', 149.0),
                ('garage', 'Scooty General Servicing', '1 service', 349.0),
                ('garage', 'Scooty Belt & Roller Check', '1 service', 199.0),
                ('garage', 'Scooty Brake Shoe Replacement (Service)', '1 service', 199.0),
                ('garage', 'Scooty Battery Check & Jumpstart', '1 service', 149.0),
                ('garage', 'Tyre Puncture Repair (Tubeless)', '1 service', 120.0),
                ('garage', 'Car General Checkup & Inspection', '1 service', 599.0),
                ('garage', 'Car Foam Wash & Interior Vacuum', '1 service', 399.0),
                ('garage', 'Car AC Filter Clean & Checkup', '1 service', 499.0),
                ('garage', 'Car Brake Pad & Disc Inspection', '1 service', 349.0),
                ('garage', 'Car Battery Jumpstart / Check', '1 service', 249.0),
                ('garage', 'Car Wheel Alignment & Balancing', '1 service', 499.0),
            ]
            cursor.execute("SELECT LOWER(category), LOWER(name), LOWER(COALESCE(unit, '')) FROM master_products")
            existing_triples = {(str(r[0]), str(r[1]), str(r[2])) for r in cursor.fetchall()} if cursor else set()
            inserted = 0
            for cat, nm, unit, pr in seed_items:
                key = (cat.lower(), nm.lower(), unit.lower())
                if key not in existing_triples:
                    cursor.execute(
                        'INSERT INTO master_products (category, name, unit, default_price) VALUES (%s, %s, %s, %s)',
                        (cat, nm, unit, pr),
                    )
                    inserted += 1
                else:
                    cursor.execute(
                        "UPDATE master_products SET default_price = %s, is_active = TRUE WHERE LOWER(category) = %s AND LOWER(name) = %s AND LOWER(COALESCE(unit, '')) = %s",
                        (pr, cat.lower(), nm.lower(), unit.lower()),
                    )
            garage_names = [nm.lower() for cat, nm, _, _ in seed_items if cat.lower() == 'garage']
            if garage_names:
                placeholders = ', '.join(['%s'] * len(garage_names))
                cursor.execute(
                    f"UPDATE master_products SET is_active = FALSE WHERE LOWER(category) = 'garage' AND LOWER(name) NOT IN ({placeholders})",
                    tuple(garage_names),
                )
            if inserted:
                print(f"[DB] ✅ Seeded {inserted} master_products")
        except Exception as e:
            print(f"[DB] ⚠️  master_products seed warning: {e}")

        # ========================================
        # SUPPORT TICKETS & LIVE CHAT TABLES
        # ========================================
        for support_sql in [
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
            "CREATE INDEX IF NOT EXISTS idx_support_tickets_user_status ON support_tickets (user_id, status)",
            "CREATE INDEX IF NOT EXISTS idx_support_messages_ticket_created ON support_messages (ticket_id, created_at)",
        ]:
            try:
                cursor.execute(support_sql)
                conn.commit()
            except Exception as e:
                conn.rollback()
                print(f"[DB] ⚠️  Support table migration skipped: {e}")

        # ========================================
        # WORKMATE4U ONBOARDING APP TABLES
        # ========================================
        for onb_sql in [
            """CREATE TABLE IF NOT EXISTS onboarding_employees (
                id VARCHAR(64) PRIMARY KEY,
                employee_id VARCHAR(64) UNIQUE NOT NULL,
                full_name VARCHAR(200) NOT NULL,
                official_email VARCHAR(255) UNIQUE NOT NULL,
                mobile_number VARCHAR(30),
                password_hash TEXT NOT NULL,
                designation VARCHAR(120) DEFAULT 'Field Verification Executive',
                role VARCHAR(64) NOT NULL DEFAULT 'FIELD_VERIFICATION_AGENT',
                assigned_team VARCHAR(120) DEFAULT 'Partner Onboarding Ops',
                reporting_manager VARCHAR(150) DEFAULT 'Onboarding Team Lead',
                assigned_region VARCHAR(120) DEFAULT 'All India',
                employment_start_date TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
                account_status VARCHAR(32) DEFAULT 'ACTIVE',
                must_change_password BOOLEAN DEFAULT FALSE,
                device_pin_hash TEXT,
                biometric_enabled BOOLEAN DEFAULT FALSE,
                device_verified BOOLEAN DEFAULT FALSE,
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
            )""",
            """CREATE TABLE IF NOT EXISTS onboarding_employee_otps (
                id VARCHAR(64) PRIMARY KEY,
                employee_id VARCHAR(64),
                identifier VARCHAR(255) NOT NULL,
                otp_code VARCHAR(16) NOT NULL,
                purpose VARCHAR(32) DEFAULT 'LOGIN',
                challenge_id VARCHAR(64),
                expires_at TIMESTAMP NOT NULL,
                verified BOOLEAN DEFAULT FALSE,
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
            )""",
            """CREATE TABLE IF NOT EXISTS onboarding_verification_cases (
                id VARCHAR(64) PRIMARY KEY,
                case_code VARCHAR(64) UNIQUE NOT NULL,
                partner_id VARCHAR(100) NOT NULL,
                source_type VARCHAR(40) DEFAULT 'partner_onboarding',
                source_id VARCHAR(100),
                status VARCHAR(40) NOT NULL DEFAULT 'ASSIGNED',
                priority VARCHAR(24) NOT NULL DEFAULT 'NORMAL',
                visit_mode VARCHAR(32) NOT NULL DEFAULT 'HOME_VISIT',
                assigned_area VARCHAR(120) DEFAULT 'All India',
                assigned_employee_id VARCHAR(64),
                team_name VARCHAR(120) DEFAULT 'Partner Onboarding Ops',
                appointment_id VARCHAR(64),
                scheduled_at TIMESTAMP,
                selected_time_slot VARCHAR(120),
                partner_notified BOOLEAN DEFAULT FALSE,
                partner_notified_at TIMESTAMP,
                return_reason TEXT,
                recommendation VARCHAR(40),
                aadhaar_verified BOOLEAN DEFAULT FALSE,
                pan_verified BOOLEAN DEFAULT FALSE,
                driving_licence_verified BOOLEAN DEFAULT FALSE,
                physical_identity_verified BOOLEAN DEFAULT FALSE,
                realtime_photo_path TEXT,
                verified_by_employee_id VARCHAR(64),
                verified_by_employee_name VARCHAR(200),
                published_to_admin_workspace BOOLEAN DEFAULT FALSE,
                draft_payload TEXT,
                sla_due_at TIMESTAMP DEFAULT (CURRENT_TIMESTAMP + INTERVAL '24 hours'),
                assigned_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                submitted_at TIMESTAMP,
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
            )""",
            """CREATE TABLE IF NOT EXISTS onboarding_verification_documents (
                id VARCHAR(64) PRIMARY KEY,
                case_id VARCHAR(64) NOT NULL,
                document_type VARCHAR(40) NOT NULL,
                document_label VARCHAR(150),
                raw_number VARCHAR(120),
                is_mandatory BOOLEAN DEFAULT TRUE,
                result VARCHAR(32) NOT NULL DEFAULT 'PENDING',
                mismatch_remarks TEXT,
                file_url TEXT,
                file_name VARCHAR(255),
                mime_type VARCHAR(80) DEFAULT 'image/jpeg',
                uploaded_source VARCHAR(40) DEFAULT 'PARTNER_APP',
                expiry_date TIMESTAMP,
                uploaded_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
                reviewed_by VARCHAR(64),
                reviewed_at TIMESTAMP
            )""",
            """CREATE TABLE IF NOT EXISTS onboarding_appointments (
                id VARCHAR(64) PRIMARY KEY,
                case_id VARCHAR(64) NOT NULL,
                case_code VARCHAR(64),
                partner_id VARCHAR(100),
                partner_name VARCHAR(200),
                category_name VARCHAR(120),
                visit_mode VARCHAR(32) DEFAULT 'HOME_VISIT',
                scheduled_at TIMESTAMP NOT NULL,
                slot_label VARCHAR(120),
                location_address TEXT,
                status VARCHAR(32) NOT NULL DEFAULT 'CONFIRMED',
                partner_phone VARCHAR(40),
                assigned_area VARCHAR(120) DEFAULT 'All India',
                assigned_employee_id VARCHAR(64),
                partner_notified BOOLEAN DEFAULT FALSE,
                notes TEXT,
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
            )""",
            """CREATE TABLE IF NOT EXISTS onboarding_employee_notifications (
                id VARCHAR(64) PRIMARY KEY,
                employee_id VARCHAR(64),
                title VARCHAR(255) NOT NULL,
                body TEXT NOT NULL,
                category VARCHAR(40) DEFAULT 'SYSTEM',
                case_id VARCHAR(64),
                is_read BOOLEAN DEFAULT FALSE,
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
            )""",
            """CREATE TABLE IF NOT EXISTS onboarding_admin_workspace_records (
                id VARCHAR(64) PRIMARY KEY,
                case_id VARCHAR(64) UNIQUE NOT NULL,
                case_code VARCHAR(64),
                partner_id VARCHAR(100) NOT NULL,
                partner_name VARCHAR(200),
                category_name VARCHAR(120),
                assigned_area VARCHAR(120),
                phone_number VARCHAR(40),
                aadhaar_verified BOOLEAN DEFAULT FALSE,
                pan_verified BOOLEAN DEFAULT FALSE,
                driving_licence_verified BOOLEAN DEFAULT FALSE,
                physical_identity_verified BOOLEAN DEFAULT FALSE,
                realtime_photo_path TEXT,
                verified_by_employee_id VARCHAR(64),
                verified_by_employee_name VARCHAR(200),
                workspace_status VARCHAR(64) DEFAULT 'VERIFIED_BY_ONBOARDING',
                verified_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
            )""",
            "CREATE INDEX IF NOT EXISTS idx_onb_cases_partner ON onboarding_verification_cases (partner_id)",
            "CREATE INDEX IF NOT EXISTS idx_onb_cases_status ON onboarding_verification_cases (status)",
            "CREATE INDEX IF NOT EXISTS idx_onb_docs_case ON onboarding_verification_documents (case_id)",
            "CREATE INDEX IF NOT EXISTS idx_onb_appts_case ON onboarding_appointments (case_id)",
            "CREATE INDEX IF NOT EXISTS idx_onb_notif_emp ON onboarding_employee_notifications (employee_id, is_read)",
            "ALTER TABLE onboarding_verification_cases ADD COLUMN IF NOT EXISTS assigned_employee_name VARCHAR(200)",
            "ALTER TABLE onboarding_verification_cases ADD COLUMN IF NOT EXISTS accepted_at TIMESTAMP",
        ]:
            try:
                cursor.execute(onb_sql)
                conn.commit()
            except Exception as e:
                conn.rollback()
                print(f"[DB] ⚠️  Onboarding table migration skipped: {e}")

        # Seed default operational onboarding agents if table is empty
        try:
            cursor.execute("SELECT COUNT(*) AS cnt FROM onboarding_employees")
            emp_cnt_row = cursor.fetchone()
            emp_cnt = emp_cnt_row['cnt'] if isinstance(emp_cnt_row, dict) else emp_cnt_row[0]
            if emp_cnt == 0:
                from werkzeug.security import generate_password_hash as _gen_pw
                default_pw_hash = _gen_pw('Workmate@2026', method='pbkdf2:sha256')
                for emp in [
                    (
                        'emp-field-001',
                        'EMP-1001',
                        'Aarav Kulkarni',
                        'field.agent@workmate4u.com',
                        '9800001001',
                        default_pw_hash,
                        'Field Verification Executive',
                        'FIELD_VERIFICATION_AGENT',
                        'Partner Onboarding Field Ops',
                        'Vikram Sharma',
                        'All India',
                    ),
                    (
                        'emp-office-001',
                        'EMP-1002',
                        'Priya Nair',
                        'office.agent@workmate4u.com',
                        '9800001002',
                        default_pw_hash,
                        'Office Verification Specialist',
                        'OFFICE_VERIFICATION_AGENT',
                        'Partner Onboarding Central Desk',
                        'Vikram Sharma',
                        'All India',
                    ),
                ]:
                    cursor.execute(
                        """INSERT INTO onboarding_employees
                           (id, employee_id, full_name, official_email, mobile_number, password_hash,
                            designation, role, assigned_team, reporting_manager, assigned_region,
                            account_status, must_change_password)
                           VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, 'ACTIVE', FALSE)
                           ON CONFLICT (employee_id) DO NOTHING""",
                        emp,
                    )
                conn.commit()
                print("[DB] ✅ Seeded default onboarding_employees (EMP-1001, EMP-1002)")
        except Exception as e:
            conn.rollback()
            print(f"[DB] ⚠️  onboarding_employees seed warning: {e}")

        # ========================================
        # CREATE SYSTEM/COMPANY USER
        # ========================================
        # Ensure a company user with id '1' exists for the platform wallet
        try:
            cursor.execute('SELECT id FROM users WHERE id = %s', ('1',))
            company_user = cursor.fetchone()
            
            if not company_user:
                print("[DB] Creating system company user...")
                cursor.execute('''
                    INSERT INTO users (
                        id, name, email, password_hash, rating, 
                        tasks_posted, tasks_completed, joined_at
                    ) VALUES (%s, %s, %s, %s, %s, %s, %s, %s)
                ''', (
                    '1',  # user_id
                    'TaskEarn System',
                    'system@taskearn.com',
                    'SYSTEM_ACCOUNT_NO_PASSWORD',
                    5.0,
                    0,
                    0,
                    datetime.datetime.now(datetime.timezone.utc).isoformat()
                ))
                print("[DB] ✅ System user created successfully")
            else:
                print("[DB] System user already exists")
        except Exception as e:
            print(f"[DB] ⚠️  System user creation warning: {e}")
            # Don't fail if user already exists or has a unique constraint issue
        
        conn.commit()
        cursor.close()
        conn.close()
        print("[DB] ✅ PostgreSQL database initialized successfully")
        
    except Exception as e:
        print(f"[DB] ❌ PostgreSQL initialization error: {e}")
        import traceback
        traceback.print_exc()
        raise


def init_sqlite_db():
    """Deprecated. SQLite support has been removed."""
    raise RuntimeError("SQLite support has been removed. Configure DATABASE_URL for PostgreSQL.")


def _harden_postgres_security():
    """
    Drop dangerous PostgreSQL extensions and set protective timeouts.
    Called automatically on every backend startup when using PostgreSQL.
    This ensures the database cannot be used for outbound network scanning
    even if an attacker gains access to the DB session.
    """
    DANGEROUS_EXTENSIONS = ['dblink', 'postgres_fdw', 'pg_net', 'http', 'plperlu', 'plpythonu']
    try:
        conn = get_postgres_connection()
        with conn.cursor() as cur:
            # Drop network-capable extensions that were used for port scanning
            for ext in DANGEROUS_EXTENSIONS:
                try:
                    cur.execute(f"DROP EXTENSION IF EXISTS {ext} CASCADE")
                    print(f"[Security] ✅ Dropped extension (if existed): {ext}")
                except Exception as ex:
                    print(f"[Security] ℹ️  Could not drop {ext}: {ex}")

            # Set DB-level statement timeout (60s max per query)
            try:
                cur.execute("ALTER DATABASE railway SET statement_timeout = '60s'")
                print("[Security] ✅ statement_timeout = 60s set on database")
            except Exception as ex:
                print(f"[Security] ℹ️  statement_timeout not set: {ex}")

            # Kill abandoned transactions after 2 minutes
            try:
                cur.execute("ALTER DATABASE railway SET idle_in_transaction_session_timeout = '120s'")
                print("[Security] ✅ idle_in_transaction_session_timeout = 120s set on database")
            except Exception as ex:
                print(f"[Security] ℹ️  idle_in_transaction_session_timeout not set: {ex}")

            # Revoke file-system access from public (only for functions that exist in pg_proc)
            for fn_name in ("pg_read_file", "pg_read_server_files", "pg_ls_dir"):
                try:
                    cur.execute(
                        "SELECT oid::regprocedure::text FROM pg_proc WHERE proname = %s",
                        (fn_name,),
                    )
                    for row in (cur.fetchall() or []):
                        sig = row[0] if isinstance(row, (list, tuple)) else row.get('oid')
                        if not sig:
                            continue
                        cur.execute("SAVEPOINT sp_revoke_fn")
                        try:
                            cur.execute(f"REVOKE EXECUTE ON FUNCTION {sig} FROM PUBLIC")
                            cur.execute("RELEASE SAVEPOINT sp_revoke_fn")
                            print(f"[Security] ✅ Revoked PUBLIC execute on {sig}")
                        except Exception:
                            cur.execute("ROLLBACK TO SAVEPOINT sp_revoke_fn")
                            cur.execute("RELEASE SAVEPOINT sp_revoke_fn")
                except Exception:
                    pass

        conn.commit()
        conn.close()
        print("[Security] ✅ PostgreSQL hardening complete")
    except Exception as e:
        print(f"[Security] ⚠️  PostgreSQL hardening skipped: {e}")


def init_db():
    """Initialize database based on configuration"""
    if not POSTGRES_AVAILABLE:
        raise RuntimeError("PostgreSQL driver not installed")

    print("[DB] Initializing PostgreSQL database...")
    init_postgres_db()
    # Harden DB security on every startup (idempotent — safe to run repeatedly)
    _harden_postgres_security()


# ========================================
# DATABASE HELPERS
# ========================================

def dict_from_row(row):
    """Convert database row to dictionary"""
    if row is None:
        return None
    if isinstance(row, dict):
        return row
    return dict(row)


def get_placeholder():
    """Get SQL placeholder for PostgreSQL."""
    return '%s'
