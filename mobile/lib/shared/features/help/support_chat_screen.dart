import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../../core/config/app_config.dart';
import '../../providers/auth_provider.dart';
import '../../../core/network/api_service.dart';
import '../../../core/storage/storage_service.dart';

/// Message model for Support Chat
enum SupportSenderType { user, agent, ai, system }

class SupportChatMessage {
  final String id;
  final String text;
  final String sender;
  final SupportSenderType senderType;
  final DateTime time;
  final String? avatar;
  final bool isSolution;

  SupportChatMessage({
    required this.id,
    required this.text,
    required this.sender,
    required this.senderType,
    required this.time,
    this.avatar,
    this.isSolution = false,
  });

  factory SupportChatMessage.fromJson(Map<String, dynamic> json) {
    final typeStr = (json['sender_type'] ?? json['senderType'] ?? 'agent').toString().toLowerCase();
    SupportSenderType sType = SupportSenderType.agent;
    if (typeStr == 'customer' || typeStr == 'user') {
      sType = SupportSenderType.user;
    } else if (typeStr == 'ai' || typeStr == 'bot' || typeStr == 'assistant') {
      sType = SupportSenderType.ai;
    } else if (typeStr == 'system') {
      sType = SupportSenderType.system;
    }

    DateTime dt = DateTime.now();
    final rawTime = json['created_at'] ?? json['time'];
    if (rawTime != null) {
      final rawStr = rawTime.toString().trim();
      final hasTz = rawStr.endsWith('Z') ||
          RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(rawStr);
      final normalized = (!hasTz && rawStr.contains('T'))
          ? '${rawStr}Z'
          : (!hasTz && RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}').hasMatch(rawStr)
              ? '${rawStr.replaceFirst(' ', 'T')}Z'
              : rawStr);
      final parsed = DateTime.tryParse(normalized);
      if (parsed != null) {
        dt = parsed.toLocal();
      }
    }

    return SupportChatMessage(
      id: json['id']?.toString() ?? 'msg_${DateTime.now().millisecondsSinceEpoch}',
      text: (json['text'] ?? json['message'] ?? '').toString(),
      sender: json['sender']?.toString() ?? (sType == SupportSenderType.user ? 'You' : 'Support Member'),
      senderType: sType,
      time: dt,
      avatar: json['avatar']?.toString(),
      isSolution: json['is_solution'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'text': text,
      'sender': sender,
      'sender_type': senderType.name,
      'time': time.toUtc().toIso8601String(),
      'avatar': avatar,
      'is_solution': isSolution,
    };
  }
}

/// Pre-defined top 3 Help & Support questions (distilled from all FAQs)
class _SupportFaqPrompt {
  final String shortLabel;
  final String question;
  final String category;
  final IconData icon;

  const _SupportFaqPrompt({
    required this.shortLabel,
    required this.question,
    required this.category,
    required this.icon,
  });
}

const List<_SupportFaqPrompt> _topSupportPrompts = [
  _SupportFaqPrompt(
    shortLabel: 'Payments, Fees & Refunds',
    question: 'I need help with a task payment, service charge, payout, or refund.',
    category: 'Payments & Service Charges',
    icon: Icons.account_balance_wallet_rounded,
  ),
  _SupportFaqPrompt(
    shortLabel: 'Task Posting & Cancellation',
    question: 'I have an issue with posting, accepting, editing, or cancelling a task.',
    category: 'Posting & Completing Tasks',
    icon: Icons.assignment_rounded,
  ),
  _SupportFaqPrompt(
    shortLabel: 'Account, KYC & Safety',
    question: 'I need assistance with KYC verification, account settings, or safety rules.',
    category: 'Account, KYC & Safety',
    icon: Icons.verified_user_rounded,
  ),
];

class SupportChatScreen extends StatefulWidget {
  final String? initialTopic;

  const SupportChatScreen({super.key, this.initialTopic});

  @override
  State<SupportChatScreen> createState() => _SupportChatScreenState();
}

class _SupportChatScreenState extends State<SupportChatScreen> {
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final FocusNode _focusNode = FocusNode();

  List<SupportChatMessage> _messages = [];
  bool _loading = true;
  bool _sending = false;
  bool _raisingTicket = false;
  String? _ticketId;
  bool _isLocalFallbackTicket = false;
  String _ticketStatus = 'open';
  _SupportFaqPrompt? _selectedPrompt;
  Timer? _pollTimer;
  io.Socket? _socket;
  String? _joinedSocketTicket;

  static const String _storageKeyPrefix = 'support_chat_history_';

  @override
  void initState() {
    super.initState();
    _initChat();
    _pollTimer = Timer.periodic(const Duration(seconds: 10), (_) => _pollServerMessages());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _disconnectSocket();
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  String get _userStorageKey {
    final uid = context.read<AuthProvider>().user?.id ?? 'guest';
    return '$_storageKeyPrefix$uid';
  }

  bool get _hasTicket => _ticketId != null && _ticketId!.isNotEmpty && !_isLocalFallbackTicket;
  bool get _isTicketExpired => _ticketStatus == 'expired';
  bool get _isTicketSolvedClosed => _ticketStatus == 'resolved' || _ticketStatus == 'closed';
  bool get _isTicketEnded => _isTicketExpired || _isTicketSolvedClosed;
  bool get _hasAgentReply => _messages.any((m) => m.senderType == SupportSenderType.agent);
  bool get _canChatWithMember =>
      _hasTicket &&
      !_isTicketEnded &&
      (_ticketStatus == 'in_progress' ||
          _ticketStatus == 'awaiting_confirmation' ||
          _ticketStatus == 'escalated' ||
          _hasAgentReply);

  bool _isLiveChatTicket(String? ticketId, {String? channel}) {
    final tid = (ticketId ?? '').trim().toUpperCase();
    if (tid.isEmpty || tid.startsWith('APP-')) return false;
    final ch = (channel ?? '').trim().toLowerCase();
    if (ch.isNotEmpty && !ch.contains('chat')) return false;
    return true;
  }

  bool _isLegacyMockCache(String? cachedJson) {
    if (cachedJson == null || cachedJson.isEmpty) return false;
    return cachedJson.contains('"welcome_1"') ||
        cachedJson.contains('Workmate AI Assistant') ||
        cachedJson.contains('Support Desk Bot');
  }

  void _clearCachedChatState() {
    StorageService.setString('${_userStorageKey}_ticket_id', '');
    StorageService.setString('${_userStorageKey}_ticket_is_local', '0');
    StorageService.setString(_userStorageKey, '');
  }

  Future<void> _initChat() async {
    // 1. Check backend first while keeping spinner visible so pre-ticket FAQs never flash & vanish
    await _checkExistingActiveTicket();

    // 2. If backend didn't return an active live-chat ticket, only restore a valid non-legacy local chat ticket
    if (!_hasTicket && mounted) {
      final cachedJson = StorageService.getString(_userStorageKey);
      final cachedTicket = StorageService.getString('${_userStorageKey}_ticket_id');
      _isLocalFallbackTicket = StorageService.getString('${_userStorageKey}_ticket_is_local') == '1';
      if (!_isLiveChatTicket(cachedTicket) || _isLocalFallbackTicket || _isLegacyMockCache(cachedJson)) {
        _clearCachedChatState();
        _isLocalFallbackTicket = false;
      } else {
        _ticketId = cachedTicket;
        if (cachedJson != null && cachedJson.isNotEmpty) {
          try {
            final list = (jsonDecode(cachedJson) as List)
                .map((e) => SupportChatMessage.fromJson(e as Map<String, dynamic>))
                .toList();
            if (list.isNotEmpty) {
              _messages = list;
            }
          } catch (_) {}
        }
        await _pollServerMessages();
      }
    }

    if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _checkExistingActiveTicket() async {
    final uid = context.read<AuthProvider>().user?.id ?? '';
    if (uid.isEmpty) return;

    try {
      final activeRes = await ApiService.get('/support/user/$uid/active-ticket');
      if (!mounted) return;
      if (activeRes is Map && activeRes['has_active_ticket'] == true && activeRes['ticket'] != null) {
        final t = Map<String, dynamic>.from(activeRes['ticket'] as Map);
        final tid = t['id']?.toString();
        final ch = t['channel']?.toString();
        if (_isLiveChatTicket(tid, channel: ch)) {
          setState(() {
            _ticketId = tid;
            _isLocalFallbackTicket = false;
            _ticketStatus = t['status']?.toString() ?? 'open';
            _messages = [];
          });
          StorageService.setString('${_userStorageKey}_ticket_id', _ticketId!);
          StorageService.setString('${_userStorageKey}_ticket_is_local', '0');
          _syncServerMessages(t['messages'] as List? ?? []);
          _ensureSocketJoined();
          return;
        }
      }

      // No active Chat ticket on backend — clear any stale local/email cache so the 3 FAQ questions stay visible
      _clearCachedChatState();
      if (mounted) {
        setState(() {
          _ticketId = null;
          _isLocalFallbackTicket = false;
          _ticketStatus = 'open';
          _messages = [];
        });
      }
    } catch (_) {}
  }

  void _ensureSocketJoined() {
    final tid = _ticketId;
    if (tid == null || tid.isEmpty || _isLocalFallbackTicket) return;
    final token = StorageService.getToken();
    if (token == null || token.isEmpty) return;

    if (_socket == null) {
      final socketBase = ApiService.baseUrl.replaceFirst(RegExp(r'/api/?$'), '');
      final sock = io.io(
        socketBase,
        io.OptionBuilder()
            .setTransports(['websocket', 'polling'])
            .disableAutoConnect()
            .setAuth({'token': token})
            .build(),
      );
      sock.onConnect((_) {
        final activeTid = _ticketId;
        if (activeTid != null && !_isLocalFallbackTicket) {
          sock.emit('join_support_ticket', {'ticketId': activeTid, 'token': token});
          _joinedSocketTicket = activeTid;
        }
      });
      sock.on('support:new_message', (data) {
        if (!mounted || data is! Map) return;
        final payload = Map<String, dynamic>.from(data);
        final evTicket = payload['ticket_id']?.toString();
        if (evTicket != null && _ticketId != null && evTicket != _ticketId) return;
        final rawMsg = payload['message'];
        if (rawMsg is Map) {
          _syncServerMessages([Map<String, dynamic>.from(rawMsg)]);
        }
      });
      sock.on('support:status_changed', (data) {
        if (!mounted || data is! Map) return;
        final payload = Map<String, dynamic>.from(data);
        final evTicket = payload['ticket_id']?.toString();
        if (evTicket != null && _ticketId != null && evTicket != _ticketId) return;
        final st = payload['status']?.toString();
        if (st != null && st.isNotEmpty) {
          setState(() => _ticketStatus = st);
        }
      });
      sock.connect();
      _socket = sock;
    } else if (_socket!.connected && _joinedSocketTicket != tid) {
      if (_joinedSocketTicket != null) {
        _socket!.emit('leave_support_ticket', {'ticketId': _joinedSocketTicket});
      }
      _socket!.emit('join_support_ticket', {'ticketId': tid, 'token': token});
      _joinedSocketTicket = tid;
    }
  }

  void _disconnectSocket() {
    if (_socket != null) {
      if (_joinedSocketTicket != null) {
        _socket!.emit('leave_support_ticket', {'ticketId': _joinedSocketTicket});
      }
      _socket!.dispose();
      _socket = null;
      _joinedSocketTicket = null;
    }
  }

  void _resetForNewTicket() {
    _disconnectSocket();
    _clearCachedChatState();
    setState(() {
      _ticketId = null;
      _isLocalFallbackTicket = false;
      _ticketStatus = 'open';
      _selectedPrompt = null;
      _messages = [];
    });
  }

  void _onTapPredefinedQuestion(_SupportFaqPrompt prompt) {
    if (_hasTicket && !_isTicketEnded) return;
    final user = context.read<AuthProvider>().user;
    final userName = user?.name ?? 'You';

    final qMsg = SupportChatMessage(
      id: 'usr_pre_${DateTime.now().millisecondsSinceEpoch}',
      text: prompt.question,
      sender: userName,
      senderType: SupportSenderType.user,
      time: DateTime.now(),
      avatar: '👤',
    );

    setState(() {
      _selectedPrompt = prompt;
      _messages = [qMsg];
    });
    _scrollToBottom();
  }

  Future<void> _raiseTicket() async {
    final prompt = _selectedPrompt;
    if (prompt == null || _raisingTicket) return;

    setState(() => _raisingTicket = true);

    final user = context.read<AuthProvider>().user;
    final uid = user?.id ?? '';
    final name = user?.name ?? 'App User';
    final email = user?.email ?? 'user@workmate4u.com';
    final phone = user?.phone ?? '';

    try {
      final createRes = await ApiService.post('/support/ticket/create', body: {
        'user_id': uid,
        'customer_name': name,
        'customer_email': email,
        'customer_phone': phone,
        'app_flavor': AppConfig.currentFlavor.name,
        'category': prompt.category,
        'subject': prompt.shortLabel,
        'message': prompt.question,
      });

      if (createRes is Map && createRes['ticket_id'] != null && mounted) {
        final tMap = createRes['ticket'] is Map
            ? Map<String, dynamic>.from(createRes['ticket'] as Map)
            : null;
        final newTid = createRes['ticket_id'].toString();
        setState(() {
          _ticketId = newTid;
          _isLocalFallbackTicket = false;
          _ticketStatus = tMap?['status']?.toString() ?? 'open';
        });
        StorageService.setString('${_userStorageKey}_ticket_id', newTid);
        StorageService.setString('${_userStorageKey}_ticket_is_local', '0');

        final serverMsgs = tMap?['messages'] as List? ?? [];
        if (serverMsgs.isNotEmpty) {
          _syncServerMessages(serverMsgs);
        } else {
          final ack = SupportChatMessage(
            id: 'sys_ack_${DateTime.now().millisecondsSinceEpoch}',
            text: 'Thank you for contacting Workmate4U Support. Your query has been submitted under Ticket #$newTid. '
                'Our Support Leader is assigning a dedicated support member, and we will reach out to you shortly.',
            sender: 'Workmate4U Support',
            senderType: SupportSenderType.system,
            time: DateTime.now(),
            avatar: '🎧',
          );
          setState(() => _messages.add(ack));
          _saveMessages();
          _scrollToBottom();
        }
        _ensureSocketJoined();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to submit support ticket right now. Please check your connection and try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _raisingTicket = false);
    }
  }

  void _saveMessages() {
    try {
      final jsonList = _messages.map((m) => m.toJson()).toList();
      StorageService.setString(_userStorageKey, jsonEncode(jsonList));
    } catch (_) {}
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent + 80,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _syncServerMessages(List rawMsgs, {String? reconcileLocalId}) {
    if (rawMsgs.isEmpty) return;
    bool hasChange = false;
    final currentIds = _messages.map((m) => m.id).toSet();

    for (final raw in rawMsgs) {
      if (raw is Map) {
        final msg = SupportChatMessage.fromJson(Map<String, dynamic>.from(raw));
        if (reconcileLocalId != null) {
          final idx = _messages.indexWhere((m) => m.id == reconcileLocalId);
          if (idx != -1 &&
              msg.senderType == SupportSenderType.user &&
              msg.text.trim() == _messages[idx].text.trim()) {
            _messages[idx] = msg;
            currentIds.add(msg.id);
            hasChange = true;
            continue;
          }
        }
        if (!currentIds.contains(msg.id)) {
          final localIdx = msg.senderType == SupportSenderType.user
              ? _messages.indexWhere(
                  (m) =>
                      (m.id.startsWith('usr_') || m.id.startsWith('usr_pre_')) &&
                      m.text.trim() == msg.text.trim(),
                )
              : -1;
          if (localIdx != -1) {
            _messages[localIdx] = msg;
          } else {
            _messages.add(msg);
          }
          currentIds.add(msg.id);
          hasChange = true;
        }
      }
    }

    if (hasChange && mounted) {
      setState(() {});
      _saveMessages();
      _scrollToBottom();
    }
  }

  Future<void> _pollServerMessages() async {
    if (!mounted || !_hasTicket) return;
    try {
      final res = await ApiService.get('/support/ticket/$_ticketId/messages');
      if (res is Map && mounted) {
        if (res['status'] != null) {
          setState(() {
            _ticketStatus = res['status'].toString();
          });
        }
        final msgs = res['messages'] as List? ?? [];
        _syncServerMessages(msgs);
        _ensureSocketJoined();
      }
    } on ApiException catch (e) {
      if (e.statusCode == 404 && mounted) {
        _resetForNewTicket();
      }
    } catch (_) {}
  }

  Future<void> _sendCustomMessage() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty || _sending || !_canChatWithMember) return;

    _msgCtrl.clear();
    setState(() => _sending = true);

    final user = context.read<AuthProvider>().user;
    final userName = user?.name ?? 'You';

    // 1. Optimistic user bubble
    final localMsgId = 'usr_${DateTime.now().millisecondsSinceEpoch}';
    final userMsg = SupportChatMessage(
      id: localMsgId,
      text: text,
      sender: userName,
      senderType: SupportSenderType.user,
      time: DateTime.now(),
      avatar: '👤',
    );

    setState(() {
      _messages.add(userMsg);
    });
    _saveMessages();
    _scrollToBottom();

    // 2. Send to server
    try {
      final sendRes = await ApiService.post('/support/ticket/$_ticketId/send', body: {
        'message': text,
        'text': text,
        'sender_name': userName,
        'sender_type': 'customer',
      });
      if (sendRes is Map && sendRes['message'] is Map) {
        _syncServerMessages(
          [Map<String, dynamic>.from(sendRes['message'] as Map)],
          reconcileLocalId: localMsgId,
        );
      }
    } on ApiException catch (e) {
      if (e.statusCode == 404 && mounted) {
        _resetForNewTicket();
      } else if (e.statusCode == 400 && mounted) {
        await _pollServerMessages();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to send message. Please check your connection.')),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showConfirmedTicketId = _hasTicket && (_canChatWithMember || _isTicketEnded);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        elevation: 0.5,
        backgroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Color(0xFF0F172A), size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        titleSpacing: 0,
        title: Row(
          children: [
            // Support Avatar with Online badge
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF2563EB), Color(0xFF4F46E5)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF2563EB).withValues(alpha: 0.25),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Center(
                    child: Icon(Icons.support_agent_rounded, color: Colors.white, size: 23),
                  ),
                ),
                Positioned(
                  bottom: -1,
                  right: -1,
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 12),

            // Header titles
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Row(
                    children: [
                      Text(
                        'Workmate4U Support',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                          letterSpacing: -0.2,
                        ),
                      ),
                      SizedBox(width: 4),
                      Icon(Icons.verified_rounded, color: Color(0xFF2563EB), size: 15),
                    ],
                  ),
                  const SizedBox(height: 1.5),
                  Row(
                    children: [
                      if (showConfirmedTicketId) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFFDBEAFE)),
                          ),
                          child: Text(
                            '#$_ticketId',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF2563EB),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        !_hasTicket
                            ? 'Select a question to raise a ticket'
                            : (_isTicketExpired
                                ? '• Session Expired (24h)'
                                : (_isTicketSolvedClosed
                                    ? '• Ticket Closed'
                                    : (_canChatWithMember
                                        ? '• Live Support Connected'
                                        : 'Awaiting Support Member'))),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: _isTicketExpired
                              ? const Color(0xFFB91C1C)
                              : (_isTicketSolvedClosed
                                  ? const Color(0xFF15803D)
                                  : (_canChatWithMember
                                      ? const Color(0xFF10B981)
                                      : const Color(0xFFD97706))),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.info_outline_rounded, color: Color(0xFF64748B), size: 22),
            onPressed: _showTicketInfoModal,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          // ── Main Chat / Pre-defined Questions Area ────────────────
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : (!_hasTicket
                    ? _buildPreTicketView()
                    : ListView.builder(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        itemCount: _messages.length,
                        itemBuilder: (ctx, i) {
                          final msg = _messages[i];
                          return _SupportMessageBubble(
                            message: msg,
                            onAskAgent: () {},
                          );
                        },
                      )),
          ),

          // ── Bottom Action / Chat Input Bar ────────────────────────
          if (!_hasTicket && _selectedPrompt != null)
            _buildRaiseTicketBar()
          else if (_hasTicket && _isTicketEnded)
            _buildClosedOrExpiredBar()
          else if (_hasTicket && !_canChatWithMember)
            _buildWaitingForAgentBar()
          else if (_canChatWithMember)
            _buildInputBar(),
        ],
      ),
    );
  }

  /// Pre-ticket top section modeled after Poster/Helper chat quick questions
  Widget _buildPreTicketView() {
    return ListView(
      controller: _scrollCtrl,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.support_agent_rounded,
                  color: Color(0xFF2563EB),
                  size: 28,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'How can we help you today?',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Tap any question below to send it and raise a support ticket. A support member will connect with you shortly (24h session).',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF64748B),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: _topSupportPrompts.map((prompt) {
                  final isSelected = _selectedPrompt == prompt;
                  return ActionChip(
                    avatar: Icon(
                      prompt.icon,
                      size: 15,
                      color: isSelected ? Colors.white : const Color(0xFF2563EB),
                    ),
                    label: Text(prompt.question),
                    backgroundColor: isSelected ? const Color(0xFF2563EB) : Colors.white,
                    side: BorderSide(
                      color: isSelected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                    ),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: isSelected ? Colors.white : const Color(0xFF1E40AF),
                    ),
                    onPressed: () => _onTapPredefinedQuestion(prompt),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        if (_messages.isNotEmpty) ...[
          const SizedBox(height: 16),
          ..._messages.map(
            (m) => _SupportMessageBubble(message: m, onAskAgent: () {}),
          ),
        ],
      ],
    );
  }

  Widget _buildRaiseTicketBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          width: double.infinity,
          height: 46,
          child: ElevatedButton.icon(
            onPressed: _raisingTicket ? null : _raiseTicket,
            icon: _raisingTicket
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                  )
                : const Icon(Icons.confirmation_number_rounded, size: 19),
            label: Text(
              _raisingTicket ? 'Submitting Ticket...' : 'Raise Ticket',
              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2563EB),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWaitingForAgentBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: const BoxDecoration(
        color: Color(0xFFFFFBEB),
        border: Border(top: BorderSide(color: Color(0xFFFDE68A))),
      ),
      child: const SafeArea(
        top: false,
        child: Row(
          children: [
            Icon(Icons.hourglass_top_rounded, size: 18, color: Color(0xFFD97706)),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Chat will unlock as soon as a Support Member accepts and replies.',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF92400E),
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildClosedOrExpiredBar() {
    final expired = _isTicketExpired;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: expired ? const Color(0xFFFEF2F2) : const Color(0xFFF0FDF4),
        border: Border(
          top: BorderSide(
            color: expired ? const Color(0xFFFECACA) : const Color(0xFFBBF7D0),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  expired ? Icons.timer_off_rounded : Icons.check_circle_rounded,
                  size: 18,
                  color: expired ? const Color(0xFFB91C1C) : const Color(0xFF15803D),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    expired
                        ? 'Your 24-hour support session has expired. Please raise a new ticket.'
                        : 'This support ticket is closed. If you have any other query, raise another ticket.',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: expired ? const Color(0xFF991B1B) : const Color(0xFF166534),
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 42,
              child: ElevatedButton.icon(
                onPressed: _resetForNewTicket,
                icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                label: const Text(
                  'Raise New Ticket',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Input Bar ───────────────────────────────────────────────────
  Widget _buildInputBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: TextField(
                  controller: _msgCtrl,
                  focusNode: _focusNode,
                  textCapitalization: TextCapitalization.sentences,
                  minLines: 1,
                  maxLines: 4,
                  style: const TextStyle(fontSize: 14, color: Color(0xFF0F172A)),
                  decoration: const InputDecoration(
                    hintText: 'Type your message to support...',
                    hintStyle: TextStyle(color: Color(0xFF94A3B8), fontSize: 13.5),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                  onSubmitted: (_) => _sendCustomMessage(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: const Color(0xFF2563EB),
                borderRadius: BorderRadius.circular(21),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF2563EB).withValues(alpha: 0.3),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: _sending
                  ? const Padding(
                      padding: EdgeInsets.all(11),
                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                    )
                  : IconButton(
                      icon: const Icon(Icons.send_rounded, color: Colors.white, size: 19),
                      onPressed: _sendCustomMessage,
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _showTicketInfoModal() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFCBD5E1),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Support Ticket Details',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
            ),
            const SizedBox(height: 14),
            _infoRow(
              'Ticket ID',
              (_hasTicket && (_canChatWithMember || _isTicketEnded))
                  ? '#$_ticketId'
                  : (_hasTicket ? 'Pending Acceptance' : 'Not Raised Yet'),
            ),
            _infoRow('Channel', 'In-App Live Chat'),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Close'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13, color: Color(0xFF64748B))),
          Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
        ],
      ),
    );
  }
}

// ── Support Chat Message Bubble Widget ─────────────────────────────
class _SupportMessageBubble extends StatelessWidget {
  final SupportChatMessage message;
  final VoidCallback onAskAgent;

  const _SupportMessageBubble({
    required this.message,
    required this.onAskAgent,
  });

  @override
  Widget build(BuildContext context) {
    final isUser = message.senderType == SupportSenderType.user;
    final isSystem = message.senderType == SupportSenderType.system;
    final isAi = message.senderType == SupportSenderType.ai;

    if (isSystem) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        alignment: Alignment.center,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message.avatar ?? '⚙️', style: const TextStyle(fontSize: 12)),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  message.text,
                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569), fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final timeStr = DateFormat('hh:mm a').format(message.time);

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.82,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (!isUser) ...[
              Container(
                width: 30,
                height: 30,
                margin: const EdgeInsets.only(right: 6, bottom: 2),
                decoration: BoxDecoration(
                  color: isAi ? const Color(0xFFEEF2FF) : const Color(0xFFECFDF5),
                  shape: BoxShape.circle,
                  border: Border.all(color: isAi ? const Color(0xFFC7D2FE) : const Color(0xFFA7F3D0)),
                ),
                child: Center(
                  child: Text(
                    isAi ? '🤖' : '🎧',
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ),
            ],
            Flexible(
              child: Container(
                decoration: BoxDecoration(
                  gradient: isUser
                      ? const LinearGradient(
                          colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        )
                      : null,
                  color: isUser
                      ? null
                      : (isAi ? Colors.white : const Color(0xFFF0FDF4)),
                  borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(16),
                    topRight: const Radius.circular(16),
                    bottomLeft: isUser ? const Radius.circular(16) : const Radius.circular(4),
                    bottomRight: isUser ? const Radius.circular(4) : const Radius.circular(16),
                  ),
                  border: isUser
                      ? null
                      : Border.all(color: isAi ? const Color(0xFFE2E8F0) : const Color(0xFFBBF7D0)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Column(
                  crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                  children: [
                    // Sender Header
                    if (!isUser) ...[
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            message.sender,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: isAi ? const Color(0xFF4F46E5) : const Color(0xFF15803D),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: isAi ? const Color(0xFFEEF2FF) : const Color(0xFFDCFCE7),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              isAi ? 'AI Support' : 'Support Team Member',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: isAi ? const Color(0xFF4338CA) : const Color(0xFF166534),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                    ],

                    // Message text
                    Text(
                      message.text,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.45,
                        color: isUser ? Colors.white : const Color(0xFF1E293B),
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 4),

                    // Timestamp
                    Text(
                      timeStr,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        color: isUser ? Colors.white.withValues(alpha: 0.75) : const Color(0xFF94A3B8),
                      ),
                    ),

                    // If AI message, offer action to talk to human agent
                    if (isAi && !message.text.contains('Connecting you to our Live Support Team Desk')) ...[
                      const SizedBox(height: 8),
                      InkWell(
                        onTap: onAskAgent,
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFBFDBFE)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.headset_mic_rounded, size: 13, color: Color(0xFF2563EB)),
                              SizedBox(width: 4),
                              Text(
                                'Need more help? Talk to Support Team',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF1D4ED8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
