"""API and authorization tests for persistent Support Chat & Admin Desk integration."""

import datetime
import os
import sys
import unittest
from contextlib import contextmanager
from unittest.mock import patch

sys.path.insert(0, os.path.dirname(__file__))

os.environ.setdefault('DATABASE_URL', 'postgresql://test:test@localhost:5432/test')
os.environ.setdefault('SECRET_KEY', 'test-secret-key-for-unit-tests-at-least-32-chars')

import jwt
import server


class InMemorySupportDB:
    """In-memory mock matching PostgreSQL RealDictCursor behavior for support_tickets/messages."""

    def __init__(self):
        self.tickets = []
        self.messages = []
        self.next_ticket_id = 1
        self.next_msg_id = 1
        self.users = {
            'u_cust': {'id': 'u_cust', 'session_token': 'sess_1', 'is_admin': False},
            'u_other': {'id': 'u_other', 'session_token': 'sess_2', 'is_admin': False},
            'u_admin': {'id': 'u_admin', 'session_token': 'sess_3', 'is_admin': True},
        }


class FakeSupportCursor:
    def __init__(self, store: InMemorySupportDB):
        self.store = store
        self._rows = []

    def execute(self, sql, params=()):
        q = ' '.join(sql.split())
        q_low = q.lower()
        self._rows = []

        if q_low.startswith('create table') or q_low.startswith('alter table') or q_low.startswith('create index'):
            return

        if 'from users where id =' in q_low:
            uid = str(params[0])
            u = self.store.users.get(uid)
            if u:
                # Return dict supporting both row[0] and dict_from_row(row)
                row = dict(u)
                if 'select session_token' in q_low:
                    row[0] = u['session_token']
                elif 'select is_admin' in q_low:
                    row[0] = u['is_admin']
                self._rows = [row]
            return

        if q_low.startswith('select ticket_number from support_tickets where ticket_number like'):
            like_pat = str(params[0]).rstrip('%')
            self._rows = [
                {'ticket_number': t['ticket_number']}
                for t in reversed(self.store.tickets)
                if str(t.get('ticket_number') or '').startswith(like_pat)
            ]
            return

        if q_low.startswith('insert into support_tickets'):
            tid = self.store.next_ticket_id
            self.store.next_ticket_id += 1
            now = datetime.datetime.now(datetime.timezone.utc)
            row = {
                'id': tid,
                'ticket_number': params[0],
                'channel': 'Chat',
                'user_id': params[1],
                'customer_name': params[2],
                'customer_email': params[3],
                'customer_phone': params[4],
                'app_flavor': params[5],
                'subject': params[6],
                'category': params[7],
                'priority': 'Medium',
                'status': 'open',
                'assigned_admin_id': None,
                'assigned_to': None,
                'sla_expires_in': '24 hrs',
                'expires_at': params[8] if len(params) > 8 else (now + datetime.timedelta(hours=24)),
                'closure_reason': None,
                'created_at': now,
                'updated_at': now,
                'last_message_at': now,
                'resolved_at': None,
                'closed_at': None,
            }
            self.store.tickets.append(row)
            self._rows = [dict(row)]
            return

        if q_low.startswith('update support_tickets set ticket_number ='):
            t_num, tid = params[0], int(params[1])
            for t in self.store.tickets:
                if t['id'] == tid:
                    t['ticket_number'] = t_num
            return

        if q_low.startswith('insert into support_messages'):
            mid = self.store.next_msg_id
            self.store.next_msg_id += 1
            now = datetime.datetime.now(datetime.timezone.utc)
            if "'customer'" in q_low:
                ticket_id, ticket_number, sender_id, sender_name, message = params
                sender_type = 'customer'
                is_solution = False
            elif "'system'" in q_low:
                if len(params) == 3:
                    ticket_id, ticket_number, message = params
                    sender_id, sender_name, is_solution = 'system', 'Workmate4U Support', False
                else:
                    ticket_id, ticket_number, sender_id, message, is_solution = params
                    sender_name = 'Workmate4U Support'
                sender_type = 'system'
            else:
                if len(params) == 5:
                    ticket_id, ticket_number, sender_id, sender_name, message = params
                    is_solution = False
                else:
                    ticket_id, ticket_number, sender_id, sender_name, message, is_solution = params
                sender_type = 'agent'
            msg = {
                'id': mid,
                'ticket_id': ticket_id,
                'ticket_number': ticket_number,
                'sender_id': sender_id,
                'sender_name': sender_name,
                'sender_type': sender_type,
                'message': message,
                'is_solution': is_solution,
                'created_at': now,
            }
            self.store.messages.append(msg)
            self._rows = [dict(msg)]
            return

        if q_low.startswith("update support_tickets set status = 'expired'"):
            tid = int(params[-1])
            for t in self.store.tickets:
                if t['id'] == tid:
                    t['status'] = 'expired'
                    t['closure_reason'] = 'session_expired_24h'
                    t['closed_at'] = datetime.datetime.now(datetime.timezone.utc)
                    self._rows = [dict(t)]
            return

        if q_low.startswith('update support_tickets set status ='):
            new_status = params[0]
            tid = int(params[-1])
            for t in self.store.tickets:
                if t['id'] == tid:
                    t['status'] = new_status
                    if len(params) == 4 and 'assigned_admin_id' in q_low:
                        t['assigned_admin_id'] = t['assigned_admin_id'] or params[1]
                        t['assigned_to'] = t['assigned_to'] or params[2]
                    elif len(params) == 4 and 'closure_reason' in q_low:
                        if params[1] is not None:
                            t['assigned_to'] = params[1]
                        if params[2] is not None:
                            t['closure_reason'] = params[2]
                    t['updated_at'] = datetime.datetime.now(datetime.timezone.utc)
                    t['last_message_at'] = t['updated_at']
                    if new_status == 'resolved':
                        t['resolved_at'] = t['updated_at']
                    elif new_status in ('closed', 'expired'):
                        t['closed_at'] = t['updated_at']
                    self._rows = [dict(t)]
            return

        if q_low.startswith('update support_tickets set last_message_at'):
            tid = int(params[0])
            for t in self.store.tickets:
                if t['id'] == tid:
                    t['last_message_at'] = datetime.datetime.now(datetime.timezone.utc)
            return

        if 'from support_messages where ticket_id =' in q_low:
            tid = int(params[0])
            self._rows = [dict(m) for m in self.store.messages if m['ticket_id'] == tid]
            return

        if 'from support_tickets where user_id =' in q_low:
            uid = str(params[0])
            matches = [
                dict(t) for t in reversed(self.store.tickets)
                if str(t.get('user_id') or '') == uid and t.get('status') not in ('resolved', 'closed', 'expired')
            ]
            self._rows = matches[:1]
            return

        if 'from support_tickets where ticket_number =' in q_low:
            ref = str(params[0])
            num_id = int(params[1]) if len(params) > 1 else -1
            for t in self.store.tickets:
                if t['ticket_number'] == ref or t['id'] == num_id:
                    self._rows = [dict(t)]
                    return
            return

        if 'from support_tickets' in q_low:
            rows = list(reversed(self.store.tickets))
            if 'lower(status) =' in q_low:
                st = str(params[0]).lower()
                rows = [r for r in rows if (r.get('status') or '').lower() == st]
            self._rows = [dict(r) for r in rows]
            return

    def fetchone(self):
        return self._rows[0] if self._rows else None

    def fetchall(self):
        return list(self._rows)


class FakeConn:
    def commit(self):
        pass

    def rollback(self):
        pass

    def close(self):
        pass


def _make_token(user_id, email='user@test.com', app_type='poster'):
    payload = {
        'user_id': user_id,
        'email': email,
        'app_type': app_type,
        'exp': datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=1),
    }
    return jwt.encode(payload, server.config.SECRET_KEY, algorithm='HS256')


class SupportChatIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.store = InMemorySupportDB()
        server._SUPPORT_TABLES_ENSURED = True
        self.client = server.app.test_client()
        self.cust_token = _make_token('u_cust', 'cust@workmate4u.com', 'poster')
        self.other_token = _make_token('u_other', 'other@workmate4u.com', 'poster')
        self.admin_token = _make_token('u_admin', 'admin@workmate4u.com', 'poster')

        @contextmanager
        def fake_get_db():
            yield FakeSupportCursor(self.store), FakeConn()

        self.db_patch = patch.object(server, 'get_db', fake_get_db)
        self.sock_patch = patch.object(server.socketio, 'emit')
        self.fcm_patch = patch.object(server, 'send_fcm_to_user', return_value=True)
        self.db_patch.start()
        self.mock_emit = self.sock_patch.start()
        self.mock_fcm = self.fcm_patch.start()

    def tearDown(self):
        self.db_patch.stop()
        self.sock_patch.stop()
        self.fcm_patch.stop()

    def test_auth_and_authorization_guards(self):
        # Unauthenticated mobile & admin endpoints must return 401
        self.assertEqual(self.client.post('/api/support/ticket/create', json={}).status_code, 401)
        self.assertEqual(self.client.get('/api/admin/support/tickets').status_code, 401)

        # Non-admin must get 403 on admin endpoints
        r_admin = self.client.get(
            '/api/admin/support/tickets',
            headers={'Authorization': f'Bearer {self.cust_token}'},
        )
        self.assertEqual(r_admin.status_code, 403)

    def test_end_to_end_ticket_lifecycle_and_duplicate_text(self):
        cust_headers = {'Authorization': f'Bearer {self.cust_token}'}
        other_headers = {'Authorization': f'Bearer {self.other_token}'}
        admin_headers = {'Authorization': f'Bearer {self.admin_token}'}

        # 1. Customer creates a ticket -> TKTC-YYMM-001 + automated acknowledgement
        r_create = self.client.post('/api/support/ticket/create', headers=cust_headers, json={
            'user_id': 'u_cust',
            'customer_name': 'Sakshi',
            'customer_email': 'sakshi@example.com',
            'customer_phone': '9876543210',
            'category': 'Payments & Service Charges',
            'message': 'Need help with refund',
        })
        self.assertEqual(r_create.status_code, 201)
        d_create = r_create.get_json()
        self.assertTrue(d_create['success'])
        tid = d_create['ticket_id']
        expected_yymm = datetime.datetime.now(server._IST_TZ).strftime('%y%m')
        self.assertEqual(tid, f'TKTC-{expected_yymm}-001')
        self.assertEqual(len(d_create['ticket']['messages']), 2)
        self.assertEqual(d_create['ticket']['messages'][1]['sender_type'], 'system')

        # Another user cannot read or post to Sakshi's ticket
        self.assertEqual(self.client.get(f'/api/support/ticket/{tid}/messages', headers=other_headers).status_code, 403)
        self.assertEqual(
            self.client.post(f'/api/support/ticket/{tid}/send', headers=other_headers, json={'message': 'hi'}).status_code,
            403,
        )

        # 2. Customer sends two identical messages ("ok", "ok") -> both stored with distinct IDs
        r_s1 = self.client.post(f'/api/support/ticket/{tid}/send', headers=cust_headers, json={'message': 'ok'})
        r_s2 = self.client.post(f'/api/support/ticket/{tid}/send', headers=cust_headers, json={'message': 'ok'})
        self.assertEqual(r_s1.status_code, 200)
        self.assertEqual(r_s2.status_code, 200)
        self.assertNotEqual(r_s1.get_json()['message']['id'], r_s2.get_json()['message']['id'])
        self.assertEqual(len(r_s2.get_json()['messages']), 4)

        # 3. Active ticket lookup returns ticket + all 4 messages
        r_act = self.client.get('/api/support/user/u_cust/active-ticket', headers=cust_headers)
        self.assertEqual(r_act.status_code, 200)
        self.assertTrue(r_act.get_json()['has_active_ticket'])
        self.assertEqual(len(r_act.get_json()['ticket']['messages']), 4)

        # 4. Admin lists tickets & replies -> updates status to in_progress, emits Socket.IO + FCM
        r_list = self.client.get('/api/admin/support/tickets?status=open', headers=admin_headers)
        self.assertEqual(r_list.status_code, 200)
        self.assertEqual(r_list.get_json()['count'], 1)

        r_reply = self.client.post(f'/api/admin/support/tickets/{tid}/reply', headers=admin_headers, json={
            'message': 'Refund initiated to your UPI.',
            'sender_name': 'Support Lead',
        })
        self.assertEqual(r_reply.status_code, 200)
        self.assertEqual(r_reply.get_json()['status'], 'in_progress')
        self.assertEqual(r_reply.get_json()['message']['sender_type'], 'agent')
        self.mock_fcm.assert_called_once()

        # Verify Socket.IO emitted to both ticket room and admin desk
        emitted_rooms = [kw.kwargs.get('room') for kw in self.mock_emit.call_args_list]
        self.assertIn(f'support_ticket_{tid}', emitted_rooms)
        self.assertIn('support_admin_desk', emitted_rooms)

        # 5. Admin resolves ticket -> active ticket lookup returns false -> next create opens TKTC-YYMM-002
        r_stat = self.client.patch(f'/api/admin/support/tickets/{tid}/status', headers=admin_headers, json={
            'status': 'resolved',
        })
        self.assertEqual(r_stat.status_code, 200)
        self.assertEqual(r_stat.get_json()['ticket']['status'], 'resolved')

        r_act2 = self.client.get('/api/support/user/u_cust/active-ticket', headers=cust_headers)
        self.assertFalse(r_act2.get_json()['has_active_ticket'])

        r_create2 = self.client.post('/api/support/ticket/create', headers=cust_headers, json={
            'user_id': 'u_cust',
            'customer_name': 'Sakshi',
            'message': 'New question',
        })
        self.assertEqual(r_create2.status_code, 201)
        tid2 = r_create2.get_json()['ticket_id']
        self.assertEqual(tid2, f'TKTC-{expected_yymm}-002')

        # 6. Simulate 24h expiry -> polling marks ticket expired and blocks further sends
        self.store.tickets[-1]['expires_at'] = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=5)
        r_poll = self.client.get(f'/api/support/ticket/{tid2}/messages', headers=cust_headers)
        self.assertEqual(r_poll.status_code, 200)
        self.assertEqual(r_poll.get_json()['status'], 'expired')
        r_send_exp = self.client.post(f'/api/support/ticket/{tid2}/send', headers=cust_headers, json={'message': 'too late'})
        self.assertEqual(r_send_exp.status_code, 400)
        self.assertTrue(r_send_exp.get_json()['expired'])

    def test_internal_support_event_and_socket_room_join(self):
        # Missing or wrong X-AI-Token rejected
        self.assertEqual(self.client.post('/api/internal/support-event', json={'ticket_id': 'TK-1001'}).status_code, 401)
        self.assertEqual(
            self.client.post(
                '/api/internal/support-event',
                headers={'X-AI-Token': 'wrong'},
                json={'ticket_id': 'TK-1001'},
            ).status_code,
            401,
        )

        # Valid X-AI-Token triggers Socket.IO broadcast + FCM
        r_ev = self.client.post(
            '/api/internal/support-event',
            headers={'X-AI-Token': server._AI_TEAM_TOKEN},
            json={
                'ticket_id': 'TK-1001',
                'event': 'support:new_message',
                'payload': {'ticket_id': 'TK-1001', 'message': {'id': 'db-msg-99', 'text': 'Hello'}},
                'user_id': 'u_cust',
                'fcm_title': 'Support Reply (#TK-1001)',
                'fcm_body': 'Hello',
            },
        )
        self.assertEqual(r_ev.status_code, 200)
        self.mock_fcm.assert_called_once()
        emitted_rooms = [kw.kwargs.get('room') for kw in self.mock_emit.call_args_list]
        self.assertIn('support_ticket_TK-1001', emitted_rooms)
        self.assertIn('support_admin_desk', emitted_rooms)

        # Socket.IO join_support_ticket allows ticket owner and rejects non-owner
        cust_headers = {'Authorization': f'Bearer {self.cust_token}'}
        r_create = self.client.post('/api/support/ticket/create', headers=cust_headers, json={
            'user_id': 'u_cust',
            'customer_name': 'Sakshi',
            'message': 'Room auth test',
        })
        tid = r_create.get_json()['ticket_id']
        with patch.object(server.socketio, 'enter_room') as mock_enter:
            server.join_support_ticket('sid_other', {'ticketId': tid, 'token': self.other_token})
            mock_enter.assert_not_called()
            server.join_support_ticket('sid_cust', {'ticketId': tid, 'token': self.cust_token})
            mock_enter.assert_called_once_with('sid_cust', f'support_ticket_{tid}')


if __name__ == '__main__':
    unittest.main(verbosity=2)
