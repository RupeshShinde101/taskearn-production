"""Unit tests for Partner verification gating, 5 km Store discovery, 120s fallback, and 2-stage Escrow."""

import datetime
import json
import os
import sys
import unittest
from unittest.mock import MagicMock, patch

sys.path.insert(0, os.path.dirname(__file__))

import partner_marketplace as pm


class FakeCursor:
    def __init__(self, handler):
        self._handler = handler
        self._result = []

    def execute(self, sql, params=()):
        self._result = self._handler(sql, params) or []

    def fetchone(self):
        return self._result[0] if self._result else None

    def fetchall(self):
        return list(self._result)


class FakeConn:
    def __init__(self):
        self.committed = False

    def commit(self):
        self.committed = True

    def rollback(self):
        pass


class PartnerMarketplaceTests(unittest.TestCase):
    def test_vehicle_normalization_and_unlocks(self):
        self.assertEqual(pm.normalize_vehicle_category('Two Wheeler (Bike / Scooter)'), 'bike')
        self.assertEqual(pm.normalize_vehicle_category('Three Wheeler (Auto / Rickshaw)'), 'auto')
        self.assertEqual(pm.normalize_vehicle_category('Four Wheeler (Car / Taxi)'), 'car')
        self.assertEqual(pm.normalize_vehicle_category('Commercial / Tempo / Pickup Truck'), 'tempo')

        bike_cats = pm.VEHICLE_CATEGORY_MAP['bike']
        self.assertIn('delivery', bike_cats)
        self.assertIn('grocery', bike_cats)
        self.assertIn('shopping', bike_cats)
        self.assertNotIn('moving_packing', bike_cats)

    def test_haversine_5km_boundary(self):
        # Pune Shivajinagar -> ~3.5 km away
        d_near = pm.haversine_km(18.5204, 73.8567, 18.5450, 73.8750)
        self.assertLessEqual(d_near, 5.0)
        # > 10 km away
        d_far = pm.haversine_km(18.5204, 73.8567, 18.6204, 73.9567)
        self.assertGreater(d_far, 5.0)

    def test_bike_partner_can_accept_delivery_grocery_shopping_only(self):
        def handler(sql, params):
            if 'FROM users' in sql:
                return [{'kyc_status': 'verified', 'physical_verification_status': 'none'}]
            if 'FROM partner_vehicles' in sql:
                return [{'vehicle_category': 'bike'}]
            if 'FROM partner_skill_verifications' in sql:
                return []
            return []

        cur = FakeCursor(handler)
        fake_srv = MagicMock()
        fake_srv.PH = '%s'
        fake_srv.dict_from_row.side_effect = lambda r: r
        with patch.object(pm, '_srv', return_value=fake_srv):
            ok, _, _ = pm.partner_can_accept_category(cur, 'P1', 'delivery')
            self.assertTrue(ok)
            ok, _, _ = pm.partner_can_accept_category(cur, 'P1', 'grocery')
            self.assertTrue(ok)
            ok, _, _ = pm.partner_can_accept_category(cur, 'P1', 'shopping')
            self.assertTrue(ok)

            ok_move, _, code_move = pm.partner_can_accept_category(cur, 'P1', 'moving_packing')
            self.assertFalse(ok_move)
            self.assertEqual(code_move, 'NEEDS_VEHICLE_VERIFICATION')

            ok_elec, _, code_elec = pm.partner_can_accept_category(cur, 'P1', 'electrician')
            self.assertFalse(ok_elec)
            self.assertEqual(code_elec, 'NEEDS_PHYSICAL_ONBOARDING')

    def test_per_skill_physical_verification_isolation(self):
        def handler(sql, params):
            if 'FROM users' in sql:
                return [{'kyc_status': 'approved', 'physical_verification_status': 'verified'}]
            if 'FROM partner_skill_verifications' in sql:
                return [{'skill_slug': 'electrician'}]
            return []

        cur = FakeCursor(handler)
        fake_srv = MagicMock()
        fake_srv.PH = '%s'
        fake_srv.dict_from_row.side_effect = lambda r: r
        with patch.object(pm, '_srv', return_value=fake_srv):
            ok_elec, _, _ = pm.partner_can_accept_category(cur, 'P2', 'electrician')
            self.assertTrue(ok_elec)

            ok_plumb, _, code_plumb = pm.partner_can_accept_category(cur, 'P2', 'plumbing')
            self.assertFalse(ok_plumb)
            self.assertEqual(code_plumb, 'NEEDS_SKILL_VERIFICATION')

    def test_stage2_escrow_commission_split_12_percent(self):
        executed = []

        def handler(sql, params):
            executed.append((sql, params))
            return []

        cur = FakeCursor(handler)
        fake_srv = MagicMock()
        fake_srv.PH = '%s'
        fake_srv.get_or_create_wallet.side_effect = [
            {'id': 11, 'balance': 100.0},  # partner wallet
            {'id': 1, 'balance': 500.0},   # platform wallet
        ]

        with patch.object(pm, '_srv', return_value=fake_srv):
            res = pm._release_delivery_escrow_locked(
                cur,
                {
                    'id': 9,
                    'task_id': 42,
                    'partner_id': 'P_RIDER',
                    'delivery_fee': 100.0,
                    'poster_platform_fee': 12.0,
                },
                '2026-12-04T12:00:00+00:00',
            )

        self.assertEqual(res['commission'], 12.0)
        self.assertEqual(res['partnerNet'], 88.0)
        self.assertEqual(res['partnerId'], 'P_RIDER')
        # Verify partner wallet credited ₹88 and platform wallet credited ₹24 (12 + 12)
        wallet_updates = [p for s, p in executed if 'UPDATE wallets' in s]
        self.assertEqual(wallet_updates[0][0], 188.0)
        self.assertEqual(wallet_updates[1][0], 524.0)

    def test_store_reliability_score_accept_and_reject(self):
        executed = []

        def handler(sql, params):
            executed.append((sql, params))
            return []

        cur = FakeCursor(handler)
        fake_srv = MagicMock()
        fake_srv.PH = '%s'
        with patch.object(pm, '_srv', return_value=fake_srv):
            pm._apply_store_score_event(cur, 7, accepted=True)
            pm._apply_store_score_event(cur, 7, accepted=False, is_timeout=True)

        updates = [(sql, params) for sql, params in executed if 'UPDATE partner_stores' in sql]
        self.assertEqual(len(updates), 2)
        self.assertIn('COALESCE(consecutive_accepts, 0) + 1', updates[0][0])
        self.assertIn('timeout_count = COALESCE(timeout_count, 0) + 1', updates[1][0])
        self.assertIn('reliability_score = GREATEST(0.0, COALESCE(reliability_score, 80.0) - 6.0)', updates[1][0])

    def test_migration_commits_per_statement_and_server_exposes_wsgi_app(self):
        with open(os.path.join(os.path.dirname(__file__), 'database.py'), 'r', encoding='utf-8') as f:
            db_src = f.read()
        with open(os.path.join(os.path.dirname(__file__), 'server.py'), 'r', encoding='utf-8') as f:
            srv_src = f.read()
        with open(os.path.join(os.path.dirname(__file__), 'Procfile'), 'r', encoding='utf-8') as f:
            procfile = f.read()
        with open(os.path.join(os.path.dirname(__file__), 'railway.json'), 'r', encoding='utf-8') as f:
            railway_cfg = f.read()

        # Every mig_sql iteration must commit inside the try block before any later failure rolls back
        mig_block = db_src.split('for mig_sql in [', 1)[1].split('except Exception as e:', 1)[0]
        self.assertIn('conn.commit()', mig_block)
        self.assertIn('app.wsgi_app = WSGIApp(socketio, app.wsgi_app)', srv_src)
        self.assertIn('def _get_or_create_legacy_wallet(', srv_src)
        self.assertIn('server:wsgi_app', procfile)
        self.assertIn('server:wsgi_app', railway_cfg)
        self.assertNotIn('request.sid', srv_src)
        self.assertIn('def connect(sid, environ, auth=None):', srv_src)
        self.assertIn('def disconnect(sid):', srv_src)

    def test_verified_vehicles_accept_grocery_shopping_delivery_and_human_labels(self):
        # 1. Human-readable vehicle_category ('Two-Wheeler') + 'Grocery & Shopping' / 'Delivery & Pickup'
        def handler_human(sql, params):
            if 'FROM users' in sql:
                return [{'kyc_status': 'verified', 'physical_verification_status': 'none', 'vehicle_verification_status': 'verified'}]
            if 'FROM partner_vehicles' in sql:
                return [{'vehicle_category': 'Two-Wheeler'}]
            return []

        cur = FakeCursor(handler_human)
        fake_srv = MagicMock()
        fake_srv.PH = '%s'
        fake_srv.dict_from_row.side_effect = lambda r: r
        with patch.object(pm, '_srv', return_value=fake_srv):
            for cat in ('Grocery & Shopping', 'Shopping & Errands', 'Delivery & Pickup', 'grocery', 'shopping', 'delivery'):
                ok, _, code = pm.partner_can_accept_category(cur, 'P_BIKE', cat)
                self.assertTrue(ok, f'Expected {cat} allowed for Two-Wheeler, got code={code}')

        # 2. Legacy Admin approval: users.vehicle_verification_status == 'verified', empty partner_vehicles & kyc_status == 'none'
        def handler_legacy(sql, params):
            if 'FROM users' in sql:
                return [{'kyc_status': 'none', 'physical_verification_status': 'none', 'vehicle_verification_status': 'verified', 'partner_subcategory': 'auto'}]
            if 'FROM vehicle_verification_requests' in sql:
                return [{'skills': 'Delivery, Moving & Packing'}]
            return []

        cur2 = FakeCursor(handler_legacy)
        with patch.object(pm, '_srv', return_value=fake_srv):
            for cat in ('Grocery & Shopping', 'Shopping', 'Delivery', 'Moving & Packing'):
                ok, _, code = pm.partner_can_accept_category(cur2, 'P_AUTO', cat)
                self.assertTrue(ok, f'Expected {cat} allowed for legacy verified Auto, got code={code}')

    def test_tasks_status_widened_and_webhook_guards_list_notes(self):
        with open(os.path.join(os.path.dirname(__file__), 'database.py'), 'r', encoding='utf-8') as f:
            db_src = f.read()
        with open(os.path.join(os.path.dirname(__file__), 'server.py'), 'r', encoding='utf-8') as f:
            srv_src = f.read()
        with open(os.path.join(os.path.dirname(__file__), 'partner_marketplace.py'), 'r', encoding='utf-8') as f:
            pm_src = f.read()

        # 'pending_store_acceptance' (24 chars) requires tasks.status > VARCHAR(20)
        self.assertIn('ALTER TABLE tasks ALTER COLUMN status TYPE VARCHAR(50)', db_src)
        self.assertIn('ALTER TABLE tasks ALTER COLUMN status TYPE VARCHAR(50)', pm_src)
        self.assertIn("'notes': {", pm_src)
        # Webhook must coerce list notes ([]) safely instead of calling list.get()
        self.assertIn('isinstance(raw_notes, dict)', srv_src)
        self.assertIn("('payment.authorized', 'payment.captured', 'order.paid')", srv_src)

    def test_store_order_locking_uses_for_update_of_so(self):
        with open(os.path.join(os.path.dirname(__file__), 'partner_marketplace.py'), 'r', encoding='utf-8') as f:
            pm_src = f.read()

        # PostgreSQL rejects bare FOR UPDATE when paired with LEFT JOIN
        self.assertIn('FOR UPDATE OF so', pm_src)
        for line in pm_src.splitlines():
            stripped = line.strip()
            if 'FOR UPDATE' in stripped and not stripped.startswith(('"""', '#', "'''")):
                self.assertTrue(
                    stripped in ('FOR UPDATE OF so', 'FOR UPDATE SKIP LOCKED')
                    or 'FROM task_escrow WHERE task_id =' in stripped,
                    f'Unexpected FOR UPDATE clause that may fail on LEFT JOIN: {stripped}',
                )

    def test_purge_user_records_cleans_all_fk_tables(self):
        with open(os.path.join(os.path.dirname(__file__), 'server.py'), 'r', encoding='utf-8') as f:
            srv_src = f.read()

        purge_block = srv_src.split('def _purge_user_records(', 1)[1].split('def admin_delete_user(', 1)[0]
        for expected in (
            'partner_stores',
            'store_orders',
            'task_escrow',
            'partner_vehicles',
            'partner_skill_verifications',
            'poster_profiles',
            'partner_profiles',
            'disputes',
            'bookmarks',
            'user_reports',
            'user_blocks',
            'scheduled_tasks',
            'rated_id',
            'poster_id',
            'DELETE FROM tasks WHERE posted_by =',
            'DELETE FROM users WHERE id =',
        ):
            self.assertIn(expected, purge_block)
        self.assertNotIn('SET posted_by = NULL', srv_src)
        self.assertNotIn('WHERE helper_id =', purge_block)


if __name__ == '__main__':
    unittest.main(verbosity=2)
