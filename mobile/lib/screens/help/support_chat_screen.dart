import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../core/app_config.dart';
import '../../providers/auth_provider.dart';
import '../../services/api_service.dart';
import '../../services/storage_service.dart';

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
      final parsed = DateTime.tryParse(rawTime.toString());
      if (parsed != null) dt = parsed.toLocal();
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
      'time': time.toIso8601String(),
      'avatar': avatar,
      'is_solution': isSolution,
    };
  }
}

/// Instant FAQ Knowledge Base for the AI Assistant
class _FaqAiTopic {
  final String chipLabel;
  final String question;
  final String category;
  final String answer;
  final IconData icon;

  const _FaqAiTopic({
    required this.chipLabel,
    required this.question,
    required this.category,
    required this.answer,
    required this.icon,
  });
}

const List<_FaqAiTopic> _faqAiLibrary = [
  _FaqAiTopic(
    chipLabel: 'Payment & Service Fee',
    question: 'What is Workmate4U\'s Service Charge and how do payments work?',
    category: 'Payments & Service Charges',
    icon: Icons.account_balance_wallet_rounded,
    answer:
        'Workmate4U charges a small transparent service fee on each transaction to cover platform maintenance, secure payment gateway costs, customer support, and user verification.\n\n• For Posters: You can pay securely via UPI, Net Banking, or Debit/Credit Cards. Payments are held safely in escrow and only released after you verify the completed task.\n• For Helpers: Once the task is completed and approved, payout is processed directly to your registered bank account or UPI ID within 24–48 business hours.\n• Taxes: All charges are inclusive of GST in accordance with Indian regulations. No hidden charges!',
  ),
  _FaqAiTopic(
    chipLabel: 'How to Post a Task',
    question: 'How do I post a new task on Workmate4U?',
    category: 'Posting Tasks',
    icon: Icons.assignment_rounded,
    answer:
        'Posting a task is quick and simple:\n\n1. Tap "Post a Task" from the Home or Tasks tab.\n2. Select your category (e.g., Delivery, Repair, Home, Care, Shopping, or Other).\n3. Enter your task location, details, and requirements.\n4. Set your budget and review the price breakdown.\n5. Confirm and post! Verified helpers near your area will be instantly notified and can accept or offer.',
  ),
  _FaqAiTopic(
    chipLabel: 'Finding & Accepting Tasks',
    question: 'How do Helpers find and complete tasks?',
    category: 'Finding & Completing Tasks',
    icon: Icons.search_rounded,
    answer:
        'As a verified Helper:\n\n1. Go to "Browse Tasks" on your bottom navigation bar.\n2. Filter available tasks by category, distance, or offer budget.\n3. Tap on any task to view requirements and location.\n4. Tap "Accept Task" or make your offer to the Poster.\n5. Once assigned, navigate to the location, complete the task, and request Poster confirmation to receive payout.',
  ),
  _FaqAiTopic(
    chipLabel: 'Safety & In-App Calling',
    question: 'Why must all chat and calls stay inside the Workmate4U app?',
    category: 'In-App Chat, Voice Calls & Safety Regulations',
    icon: Icons.security_rounded,
    answer:
        'For your safety, security, and mutual protection:\n\n• Off-Platform Contact: Sharing private personal phone numbers, external social handles, or off-platform payment info is strictly prohibited.\n• In-App Records: In-app chat and internet calls maintain a secure, encrypted log that protects you in case of any disagreement or dispute.\n• Privacy First: Your actual phone number is never exposed to the other party.\n• Free Internet Calls: All in-app calls route over internet data and do not use your cellular talktime balance.',
  ),
  _FaqAiTopic(
    chipLabel: 'Cancellations & Refunds',
    question: 'What is the refund and cancellation policy?',
    category: 'Payments & Service Charges',
    icon: Icons.replay_rounded,
    answer:
        'Our transparent refund policy:\n\n• Before Helper Assignment: You can cancel at any time for a 100% full refund.\n• After Helper Assignment: If cancelled after a helper is en route, a small compensation fee may be given to the helper for their travel time.\n• Refund Timeline: Refunds are automatically initiated. UPI refunds reflect within 24–48 hours, while bank card refunds take 5–7 business days.',
  ),
  _FaqAiTopic(
    chipLabel: 'KYC & Profile Update',
    question: 'How do I update my profile or complete KYC verification?',
    category: 'Account & Security',
    icon: Icons.badge_rounded,
    answer:
        'To manage your profile & documents:\n\n• Basic Profile: Go to Profile > Edit Profile to update name, bio, and skills.\n• Helper KYC: Full verification (Aadhaar/PAN, address proof, vehicle DL/RC) is required to accept tasks and receive bank payouts.\n• Document Review: Government ID submissions are securely verified within 24 hours by our verification team.',
  ),
  _FaqAiTopic(
    chipLabel: 'Connect to Live Agent',
    question: 'I want to talk directly to a human support agent.',
    category: 'General Support',
    icon: Icons.support_agent_rounded,
    answer:
        'Connecting you to our Live Support Team Desk!\n\nYour support ticket is active and dispatched to our admin panel support queue. A representative will review your query and reply in this chat shortly.',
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
  String? _ticketId;
  bool _isLocalFallbackTicket = false;
  String _ticketStatus = 'open';
  Timer? _pollTimer;
  io.Socket? _socket;
  String? _joinedSocketTicket;

  static const String _storageKeyPrefix = 'support_chat_history_';

  @override
  void initState() {
    super.initState();
    _initChat();
    _pollTimer = Timer.periodic(const Duration(seconds: 12), (_) => _pollServerMessages());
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

  Future<void> _initChat() async {
    final user = context.read<AuthProvider>().user;
    final userName = user?.name ?? 'User';

    // 1. Load cached history
    final cachedJson = StorageService.getString(_userStorageKey);
    final cachedTicket = StorageService.getString('${_userStorageKey}_ticket_id');
    _isLocalFallbackTicket = StorageService.getString('${_userStorageKey}_ticket_is_local') == '1';
    if (cachedTicket != null && cachedTicket.isNotEmpty) {
      _ticketId = cachedTicket;
    }

    if (cachedJson != null && cachedJson.isNotEmpty) {
      try {
        final list = (jsonDecode(cachedJson) as List)
            .map((e) => SupportChatMessage.fromJson(e as Map<String, dynamic>))
            .toList();
        if (list.isNotEmpty) {
          setState(() {
            _messages = list;
            _loading = false;
          });
          _scrollToBottom();
        }
      } catch (_) {}
    }

    // 2. If no messages yet, insert welcome greeting
    if (_messages.isEmpty) {
      final welcome = SupportChatMessage(
        id: 'welcome_1',
        text: 'Hello $userName! 👋 Welcome to Workmate4U 24/7 Live Support.\n\n'
            'I\'m your AI Support Assistant. Tap any common question below for an instant answer, '
            'or type your message to connect directly with our support team.',
        sender: 'Workmate AI Assistant',
        senderType: SupportSenderType.ai,
        time: DateTime.now(),
        avatar: '🤖',
      );
      _messages = [welcome];
      _saveMessages();
    }

    setState(() => _loading = false);

    // 3. Connect to server ticket if available
    await _connectOrCreateServerTicket();
  }

  bool get _isTicketClosed =>
      _ticketStatus == 'resolved' || _ticketStatus == 'closed';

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

  Future<void> _startNewConversation() async {
    StorageService.setString('${_userStorageKey}_ticket_id', '');
    StorageService.setString('${_userStorageKey}_ticket_is_local', '0');
    setState(() {
      _ticketId = null;
      _isLocalFallbackTicket = false;
      _ticketStatus = 'open';
    });
    await _connectOrCreateServerTicket();
  }

  Future<void> _connectOrCreateServerTicket([String? initialMessage]) async {
    final user = context.read<AuthProvider>().user;
    final uid = user?.id ?? '';
    final name = user?.name ?? 'App User';
    final email = user?.email ?? 'user@workmate4u.com';
    final phone = user?.phone ?? '';

    // Check active ticket on server
    try {
      if (uid.isNotEmpty) {
        final activeRes = await ApiService.get('/support/user/$uid/active-ticket');
        if (activeRes is Map && activeRes['has_active_ticket'] == true && activeRes['ticket'] != null) {
          final t = Map<String, dynamic>.from(activeRes['ticket'] as Map);
          if (mounted) {
            setState(() {
              _ticketId = t['id']?.toString();
              _isLocalFallbackTicket = false;
              _ticketStatus = t['status']?.toString() ?? 'open';
            });
            StorageService.setString('${_userStorageKey}_ticket_id', _ticketId!);
            StorageService.setString('${_userStorageKey}_ticket_is_local', '0');
            _syncServerMessages(t['messages'] as List? ?? []);
            _ensureSocketJoined();
            return;
          }
        }
      }
    } catch (_) {}

    // If no active ticket, create one in shared backend DB
    try {
      final createRes = await ApiService.post('/support/ticket/create', body: {
        'user_id': uid,
        'customer_name': name,
        'customer_email': email,
        'customer_phone': phone,
        'app_flavor': AppConfig.currentFlavor.name,
        'category': widget.initialTopic ?? 'General Support',
        'subject': 'Help & Support Chat Request',
        'message': initialMessage ?? 'User opened Help & Support live chat.',
      });

      if (createRes is Map && createRes['ticket_id'] != null && mounted) {
        final tMap = createRes['ticket'] is Map
            ? Map<String, dynamic>.from(createRes['ticket'] as Map)
            : null;
        setState(() {
          _ticketId = createRes['ticket_id'].toString();
          _isLocalFallbackTicket = false;
          if (tMap != null) {
            _ticketStatus = tMap['status']?.toString() ?? 'open';
          }
        });
        StorageService.setString('${_userStorageKey}_ticket_id', _ticketId!);
        StorageService.setString('${_userStorageKey}_ticket_is_local', '0');
        if (tMap != null) {
          _syncServerMessages(tMap['messages'] as List? ?? []);
        }
        _ensureSocketJoined();
      }
    } catch (_) {
      // Local fallback ID if backend is offline — automatically binds on next send/poll
      if (_ticketId == null) {
        final localId = 'LOCAL-${DateTime.now().millisecondsSinceEpoch % 10000}';
        setState(() {
          _ticketId = localId;
          _isLocalFallbackTicket = true;
        });
        StorageService.setString('${_userStorageKey}_ticket_id', localId);
        StorageService.setString('${_userStorageKey}_ticket_is_local', '1');
      }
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
          // Reconcile any unconfirmed optimistic local message matching text + user sender
          final localIdx = msg.senderType == SupportSenderType.user
              ? _messages.indexWhere(
                  (m) => m.id.startsWith('usr_') && m.text.trim() == msg.text.trim(),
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
    if (!mounted) return;
    if (_ticketId == null || _isLocalFallbackTicket) {
      await _connectOrCreateServerTicket();
      return;
    }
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
        _ticketId = null;
        _isLocalFallbackTicket = false;
        StorageService.setString('${_userStorageKey}_ticket_id', '');
        await _connectOrCreateServerTicket();
      }
    } catch (_) {}
  }

  void _handleFaqTopicSelected(_FaqAiTopic topic) {
    final user = context.read<AuthProvider>().user;
    final userName = user?.name ?? 'You';

    // 1. Add user query bubble
    final userMsg = SupportChatMessage(
      id: 'usr_${DateTime.now().millisecondsSinceEpoch}',
      text: topic.question,
      sender: userName,
      senderType: SupportSenderType.user,
      time: DateTime.now(),
      avatar: '👤',
    );

    // 2. Add AI Assistant answer bubble
    final aiReply = SupportChatMessage(
      id: 'ai_${DateTime.now().millisecondsSinceEpoch + 1}',
      text: topic.answer,
      sender: 'Workmate AI Assistant',
      senderType: SupportSenderType.ai,
      time: DateTime.now(),
      avatar: '🤖',
    );

    setState(() {
      _messages.add(userMsg);
      _messages.add(aiReply);
    });
    _saveMessages();
    _scrollToBottom();

    // If user tapped "Connect to Live Agent", create/push ticket to Admin Desk
    if (topic.chipLabel == 'Connect to Live Agent') {
      _connectOrCreateServerTicket('Customer requested connection to live agent: "${topic.question}"');
    }
  }

  Future<void> _sendCustomMessage() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty || _sending) return;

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

    // 2. Ensure real server ticket exists (re-bind if currently local fallback or closed)
    final wasMissingOrLocal = _ticketId == null || _isLocalFallbackTicket || _isTicketClosed;
    if (wasMissingOrLocal) {
      if (_isTicketClosed) {
        StorageService.setString('${_userStorageKey}_ticket_id', '');
        _ticketId = null;
      }
      await _connectOrCreateServerTicket(text);
    }

    // 3. Send to server (skip duplicate send if ticket creation already persisted this initial text)
    try {
      if (_ticketId != null && !_isLocalFallbackTicket && !wasMissingOrLocal) {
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
      }
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        _ticketId = null;
        _isLocalFallbackTicket = false;
        StorageService.setString('${_userStorageKey}_ticket_id', '');
        await _connectOrCreateServerTicket(text);
      }
    } catch (_) {
      // Offline fallback: provide helpful immediate AI acknowledgement
      Future.delayed(const Duration(milliseconds: 700), () {
        if (!mounted) return;
        final ack = SupportChatMessage(
          id: 'sys_${DateTime.now().millisecondsSinceEpoch}',
          text: 'Your message has been logged for Ticket #${_ticketId ?? "TK-Active"}. '
              'Our support team member is reviewing your inquiry and will reply shortly.',
          sender: 'Support Desk Bot',
          senderType: SupportSenderType.system,
          time: DateTime.now(),
          avatar: '🎧',
        );
        setState(() {
          _messages.add(ack);
        });
        _saveMessages();
        _scrollToBottom();
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ticketDisplay = _ticketId != null ? '#$_ticketId' : 'Support Desk';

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
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: const Color(0xFFDBEAFE)),
                        ),
                        child: Text(
                          ticketDisplay,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _ticketStatus == 'awaiting_confirmation'
                            ? '• Solved (Pending Confirm)'
                            : (_ticketStatus == 'resolved' || _ticketStatus == 'closed'
                                ? '• Closed'
                                : '• Live Support Online'),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: _ticketStatus == 'awaiting_confirmation'
                              ? const Color(0xFFD97706)
                              : (_ticketStatus == 'resolved' ? const Color(0xFF15803D) : const Color(0xFF10B981)),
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
          // ── Quick FAQ Topic Suggestions Bar ───────────────────────
          _buildQuickSuggestionsBar(),

          // ── Main Chat Stream ──────────────────────────────────────
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    itemCount: _messages.length,
                    itemBuilder: (ctx, i) {
                      final msg = _messages[i];
                      return _SupportMessageBubble(
                        message: msg,
                        onAskAgent: () {
                          _handleFaqTopicSelected(_faqAiLibrary.last);
                        },
                      );
                    },
                  ),
          ),

          // ── Status Banner when Ticket is Resolved / Closed ────────
          if (_isTicketClosed)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: const Color(0xFFF0FDF4),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_rounded, size: 18, color: Color(0xFF15803D)),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'This ticket has been resolved. Need more help?',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF166534)),
                    ),
                  ),
                  TextButton(
                    onPressed: _startNewConversation,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'New Ticket',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF2563EB)),
                    ),
                  ),
                ],
              ),
            ),

          // ── Message Input Bar ─────────────────────────────────────
          _buildInputBar(),
        ],
      ),
    );
  }

  // ── Quick FAQ Suggestions Bar ───────────────────────────────────
  Widget _buildQuickSuggestionsBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            child: Row(
              children: [
                Icon(Icons.auto_awesome_rounded, size: 13, color: Color(0xFF2563EB)),
                SizedBox(width: 4),
                Text(
                  'FAQ Quick Answers (Tap for instant response):',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: _faqAiLibrary.map((topic) {
                final isLiveAgent = topic.chipLabel == 'Connect to Live Agent';
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ActionChip(
                    avatar: Icon(
                      topic.icon,
                      size: 14,
                      color: isLiveAgent ? Colors.white : const Color(0xFF2563EB),
                    ),
                    label: Text(topic.chipLabel),
                    backgroundColor: isLiveAgent ? const Color(0xFF2563EB) : const Color(0xFFEFF6FF),
                    side: BorderSide(
                      color: isLiveAgent ? const Color(0xFF2563EB) : const Color(0xFFBFDBFE),
                    ),
                    labelStyle: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: isLiveAgent ? Colors.white : const Color(0xFF1E40AF),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onPressed: () => _handleFaqTopicSelected(topic),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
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
            _infoRow('Ticket ID', '#${_ticketId ?? "Pending"}'),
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
