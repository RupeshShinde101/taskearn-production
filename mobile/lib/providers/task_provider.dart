import 'package:flutter/material.dart';
import '../models/task.dart';
import '../services/api_service.dart';
import '../services/location_service.dart';
import '../services/storage_service.dart';

class TaskProvider extends ChangeNotifier {
  List<Task> _browseTasks = [];
  List<Task> _myPostedTasks = [];
  List<Task> _myAcceptedTasks = [];
  List<Task> _myCompletedTasks = [];
  /// Stores fully-fetched task details (includes posterPhone etc.)
  final Map<String, Task> _detailCache = {};
  /// Poster phone numbers captured at accept time.
  /// Backed by StorageService so they survive app restarts.
  final Map<String, String> _savedPosterPhones = {};
  /// Poster names captured at accept time.
  final Map<String, String> _savedPosterNames = {};

  /// Persist a poster phone to both the in-memory map and SharedPreferences.
  void _savePhone(String taskId, String phone) {
    if (phone.trim().isEmpty) return;
    _savedPosterPhones[taskId] = phone.trim();
    StorageService.setString('pp_$taskId', phone.trim());
  }

  /// Persist a poster name to both the in-memory map and SharedPreferences.
  void _saveName(String taskId, String name) {
    if (name.trim().isEmpty || name.trim() == 'Anonymous') return;
    _savedPosterNames[taskId] = name.trim();
    StorageService.setString('pn_$taskId', name.trim());
  }

  /// Load any previously persisted poster phone for [taskId].
  String? _loadPhone(String taskId) =>
      _savedPosterPhones[taskId] ?? StorageService.getString('pp_$taskId');

  /// Load any previously persisted poster name for [taskId].
  String? _loadName(String taskId) =>
      _savedPosterNames[taskId] ?? StorageService.getString('pn_$taskId');
  bool _loadingBrowse = false;
  bool _loadingMy = false;
  final bool _disposed = false;
  String? _error;
  int _currentPage = 1;
  bool _hasMore = true;
  int _browseFetchVersion = 0;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  List<Task> get browseTasks => _browseTasks;
  List<Task> get myPostedTasks => _myPostedTasks;
  List<Task> get myAcceptedTasks => _myAcceptedTasks;
  List<Task> get myCompletedTasks => _myCompletedTasks;
  bool get isLoadingBrowse => _loadingBrowse;
  bool get isLoadingMy => _loadingMy;
  String? get error => _error;
  bool get hasMore => _hasMore;

  /// True once tasks have been fetched at least once.
  bool get hasMyTasksData =>
      _myPostedTasks.isNotEmpty ||
      _myAcceptedTasks.isNotEmpty ||
      _myCompletedTasks.isNotEmpty;

  /// Cache a list of tasks into [_browseTasks] so getTaskDetail can find them.
  void cacheTasksForBrowse(List<Task> tasks) {
    for (final t in tasks) {
      if (!_browseTasks.any((b) => b.id == t.id)) {
        _browseTasks.add(t);
      }
    }
  }

  /// Returns true if the user currently has an accepted task that is not
  /// yet fully completed. Used to enforce one-task-at-a-time rule.
  bool get hasActiveAcceptedTask {
    const activeStatuses = {
      'accepted',
      'in_progress',
      'submitted',
      'verify_pending',
      'pending_verification',
      'revision_requested',
      'completed',
    };
    return _myAcceptedTasks.any((t) => activeStatuses.contains(t.status));
  }

  /// Returns the first active accepted task, or null.
  Task? get activeAcceptedTask {
    const activeStatuses = {
      'accepted',
      'in_progress',
      'submitted',
      'verify_pending',
      'pending_verification',
      'revision_requested',
      'completed',
    };
    try {
      return _myAcceptedTasks.firstWhere((t) => activeStatuses.contains(t.status));
    } catch (_) {
      return null;
    }
  }

  Future<void> fetchBrowseTasks({
    String? category,
    String? search,
    double? lat,
    double? lng,
    double? radiusKm,
    double? minBudget,
    double? maxBudget,
    String? excludePosterId,
    String? sort,
    bool expiringSoon = false,
    bool refresh = false,
  }) async {
    if (refresh) {
      _browseFetchVersion++;
      _currentPage = 1;
      _hasMore = true;
      _browseTasks = [];
    }

    if (!_hasMore) return;

    // Capture token before await so stale responses can be detected and dropped
    final myVersion = _browseFetchVersion;
    _loadingBrowse = true;
    _error = null;
    // Use microtask so notifyListeners doesn't fire synchronously during build
    Future.microtask(notifyListeners);

    try {
      final params = <String, String>{
        'page': '$_currentPage',
        'per_page': '20',
        if (category != null && category != 'all') 'category': category,
        if (search != null && search.isNotEmpty) 'search': search,
        if (lat != null) 'lat': '$lat',
        if (lng != null) 'lng': '$lng',
        if (radiusKm != null) 'radius': '$radiusKm',
        if (minBudget != null) 'min_budget': '$minBudget',
        if (maxBudget != null) 'max_budget': '$maxBudget',
        if (excludePosterId != null && excludePosterId.isNotEmpty)
          'exclude_poster_id': excludePosterId,
        if (sort != null && sort.isNotEmpty) 'sort': sort,
        if (expiringSoon) 'expiring_soon': '1',
      };

      final data = await ApiService.get('/tasks', queryParams: params);
      final rawList = data['tasks'] as List? ?? [];
      final tasks = rawList.whereType<Map<String, dynamic>>().map((j) {
        try { return Task.fromJson(j); } catch (_) { return null; }
      }).whereType<Task>().toList();

      // Use backend pagination metadata when available, fall back to count heuristic
      final pagination = data['pagination'] as Map?;
      if (pagination != null) {
        final page = (pagination['page'] as num?)?.toInt() ?? _currentPage;
        final totalPages = (pagination['totalPages'] as num?)?.toInt() ?? 1;
        _hasMore = page < totalPages;
      } else {
        _hasMore = tasks.length >= 20;
      }

      // Discard stale response — a newer refresh has reset the list
      if (myVersion != _browseFetchVersion) {
        _loadingBrowse = false;
        _notify();
        return;
      }

      _browseTasks.addAll(tasks);
      _currentPage++;
    } catch (e) {
      _error = e.toString();
    }

    _loadingBrowse = false;
    notifyListeners();
  }

  Future<void> fetchMyTasks() async {
    _loadingMy = true;
    Future.microtask(notifyListeners);

    try {
      final data = await ApiService.get('/user/tasks');
      // API returns 'postedTasks' and 'acceptedTasks' (not 'posted'/'accepted')
      _myPostedTasks = _parseTaskList(data['postedTasks'] ?? data['posted']);
      _myAcceptedTasks = _parseTaskList(data['acceptedTasks'] ?? data['accepted']);
      _myCompletedTasks = _parseTaskList(data['completedTasks'] ?? data['completed']);
      // Auto-persist any phone numbers the backend included in list responses.
      for (final t in [..._myAcceptedTasks, ..._myPostedTasks]) {
        if (t.posterPhone != null && t.posterPhone!.trim().isNotEmpty) {
          _savePhone(t.id, t.posterPhone!);
        }
        if (t.posterName.isNotEmpty && t.posterName != 'Anonymous') {
          _saveName(t.id, t.posterName);
        }
      }
    } catch (e) {
      _error = e.toString();
    }

    _loadingMy = false;
    notifyListeners();
  }

  List<Task> _parseTaskList(dynamic raw) {
    if (raw is! List) return [];
    return raw.whereType<Map<String, dynamic>>().map((j) {
      try {
        return Task.fromJson(j);
      } catch (_) {
        return null;
      }
    }).whereType<Task>().toList();
  }

  /// Find a task by ID in all local caches (detail cache has highest priority)
  Task? _findCached(String id) {
    if (_detailCache.containsKey(id)) return _detailCache[id];
    for (final list in [_myAcceptedTasks, _myPostedTasks, _myCompletedTasks, _browseTasks]) {
      for (final t in list) {
        if (t.id == id) return t;
      }
    }
    return null;
  }

  /// Search every list cache for a non-empty posterPhone for [id].
  String? _findPhoneInAllLists(String id) {
    for (final list in [_browseTasks, _myAcceptedTasks, _myPostedTasks, _myCompletedTasks]) {
      for (final t in list) {
        if (t.id == id && t.posterPhone != null && t.posterPhone!.trim().isNotEmpty) {
          return t.posterPhone!.trim();
        }
      }
    }
    return null;
  }

  /// Search every list cache for a non-empty, non-Anonymous posterName for [id].
  String? _findNameInAllLists(String id) {
    for (final list in [_browseTasks, _myAcceptedTasks, _myPostedTasks, _myCompletedTasks]) {
      for (final t in list) {
        if (t.id == id && t.posterName.isNotEmpty && t.posterName != 'Anonymous') {
          return t.posterName;
        }
      }
    }
    return null;
  }

  /// Try to parse and store a task from an API response into the detail cache.
  /// Only caches if the parsed task has real poster info (not Anonymous).
  void _cacheDetailFromResponse(dynamic response, String taskId) {
    try {
      // Accept endpoint may wrap the task under various keys
      final Map<String, dynamic>? json = response is Map<String, dynamic>
          ? (response['task'] ?? response['data'] ?? response['acceptedTask'] ??
              response['result'] ?? response)
                  as Map<String, dynamic>?
          : null;
      if (json != null && json.isNotEmpty) {
        final task = Task.fromJson(json);
        // Only cache if we got a real task (has both a non-empty id and title).
        // This prevents the accept endpoint's bare {success:true} response from
        // being stored as a bogus task with status='active', which would cause
        // isActivePoster=true and a phone-less short-circuit in getTaskDetail().
        if (task.id.isNotEmpty &&
            task.title.isNotEmpty &&
            (task.posterName != 'Anonymous' || task.posterPhone != null)) {
          _detailCache[taskId] = task;
        }
      }
    } catch (_) {}
  }

  void clearTaskFromCache(String id) {
    _detailCache.remove(id);
    _myAcceptedTasks.removeWhere((t) => t.id == id);
    _myPostedTasks.removeWhere((t) => t.id == id);
    _browseTasks.removeWhere((t) => t.id == id);
    notifyListeners();
  }

  Future<Task?> getTaskDetail(String id, {bool forceRefresh = false}) async {
    if (id.isEmpty) return null;

    // For accepted/in-progress tasks, always fetch fresh from the API so we
    // get the full poster info (phone, avatar) that list endpoints omit.
    final cachedForType = _findCached(id);
    final isActivePoster = !forceRefresh &&
        cachedForType != null &&
        (cachedForType.status == 'posted' || cachedForType.status == 'active');

    // For open/browse tasks, use the detail cache or list cache.
    if (isActivePoster) {
      final cachedDetail = _detailCache[id];
      if (cachedDetail != null &&
          (cachedDetail.posterName != 'Anonymous' ||
              cachedDetail.posterPhone != null)) {
        return cachedDetail;
      }
      return cachedForType;
    }

    // For accepted/in-progress tasks always hit the network to get full poster info.
    bool isTaskNotFound = false;
    for (final path in ['/tasks/$id/details', '/tasks/$id']) {
      try {
        final data = await ApiService.get(path);
        final taskJson = data is Map<String, dynamic>
            ? (data['task'] ?? data['data'] ?? data)
            : null;
        if (taskJson is Map<String, dynamic>) {
          var task = Task.fromJson(taskJson);

          // If the API response omitted posterPhone or posterName, inject
          // them from our persisted sources (browse list snapshot saved at
          // accept time, or any remaining list cache entry that has it).
          final enriched = Map<String, dynamic>.from(taskJson);
          bool needsReparse = false;

          if (task.posterPhone == null || task.posterPhone!.trim().isEmpty) {
            var phone = _loadPhone(id) ?? _findPhoneInAllLists(id);
            if (phone == null && _myAcceptedTasks.isEmpty) {
              // List not loaded yet (e.g. opened from notification) — fetch now.
              try {
                await fetchMyTasks();
                phone = _findPhoneInAllLists(id);
              } catch (_) {}
            }
            if (phone != null) {
              enriched['poster_phone'] = phone;
              needsReparse = true;
            }
          }

          if (task.posterName.isEmpty || task.posterName == 'Anonymous') {
            final name = _loadName(id) ?? _findNameInAllLists(id);
            if (name != null) {
              enriched['poster_name'] = name;
              needsReparse = true;
            }
          }

          // Preserve / fetch drop/delivery location for grocery, delivery & moving tasks
          // in case /tasks/<id>/details omitted drop_location fields.
          if (task.isDeliveryCategory &&
              (task.dropLatitude == null ||
                  task.dropLongitude == null ||
                  task.dropAddress == null ||
                  task.dropAddress!.trim().isEmpty)) {
            Task? donor = cachedForType;
            if (donor == null ||
                (donor.dropLatitude == null && (donor.dropAddress == null || donor.dropAddress!.trim().isEmpty))) {
              for (final list in [_myAcceptedTasks, _myPostedTasks, _browseTasks, _myCompletedTasks]) {
                for (final t in list) {
                  if (t.id == id &&
                      (t.dropLatitude != null || (t.dropAddress != null && t.dropAddress!.trim().isNotEmpty))) {
                    donor = t;
                    break;
                  }
                }
              }
            }
            if (donor != null &&
                (donor.dropLatitude != null || (donor.dropAddress != null && donor.dropAddress!.trim().isNotEmpty))) {
              if (task.dropLatitude == null && donor.dropLatitude != null) {
                enriched['drop_location_lat'] = donor.dropLatitude;
                needsReparse = true;
              }
              if (task.dropLongitude == null && donor.dropLongitude != null) {
                enriched['drop_location_lng'] = donor.dropLongitude;
                needsReparse = true;
              }
              if ((task.dropAddress == null || task.dropAddress!.trim().isEmpty) &&
                  donor.dropAddress != null &&
                  donor.dropAddress!.trim().isNotEmpty) {
                enriched['drop_location_address'] = donor.dropAddress;
                enriched['drop_address'] = donor.dropAddress;
                needsReparse = true;
              }
            } else if (path.endsWith('/details')) {
              // Secondary fetch from /tasks/$id which includes drop_location
              try {
                final altData = await ApiService.get('/tasks/$id');
                final altJson = altData is Map<String, dynamic>
                    ? (altData['task'] ?? altData['data'] ?? altData)
                    : null;
                if (altJson is Map<String, dynamic>) {
                  if (altJson['drop_location'] != null) {
                    enriched['drop_location'] = altJson['drop_location'];
                    needsReparse = true;
                  }
                  if (altJson['drop_address'] != null && altJson['drop_address'].toString().trim().isNotEmpty) {
                    enriched['drop_address'] = altJson['drop_address'];
                    enriched['drop_location_address'] = altJson['drop_address'];
                    needsReparse = true;
                  }
                }
              } catch (_) {}
            }
          }

          if (needsReparse) {
            task = Task.fromJson(enriched);
          }

          _detailCache[id] = task;
          return task;
        }
      } on ApiException catch (e) {
        if (e.statusCode == 404 || e.message.toLowerCase().contains('not found')) {
          isTaskNotFound = true;
        }
      } catch (_) {
        // try next endpoint
      }
    }

    // If the server confirmed the task does not exist (404), clean up and return null
    // so the UI can detect that the task was cancelled/deleted by the poster.
    if (isTaskNotFound) {
      clearTaskFromCache(id);
      return null;
    }

    // Fallback: return whatever we have in cache.
    // Prefer a version that has a phone number.
    final cachedWithPhone = (() {
      final phone = _loadPhone(id) ?? _findPhoneInAllLists(id);
      if (phone == null) return null;
      // If the detailCache entry lacks the phone, prefer cachedForType if it has it
      if (cachedForType != null &&
          cachedForType.posterPhone != null &&
          cachedForType.posterPhone!.trim().isNotEmpty) {
        return cachedForType;
      }
      return null;
    })();
    if (cachedWithPhone != null) return cachedWithPhone;

    // Even if we must return a cached entry without phone, inject the
    // persisted phone so the call/WhatsApp buttons work.
    Task? result;
    if (_detailCache.containsKey(id)) result = _detailCache[id];
    result ??= cachedForType;
    if (result != null) {
      final phone = _loadPhone(id) ?? _findPhoneInAllLists(id);
      if (phone != null &&
          (result.posterPhone == null || result.posterPhone!.trim().isEmpty)) {
        result = Task.fromJson({
          ...result.toJson(),
          'poster_phone': phone,
        });
      }
    }

    // Last resort: refresh MY tasks list to get fresh status for
    // in-progress / completed tasks — this hits /user/tasks which works.
    try {
      await fetchMyTasks();
      final myRefreshed = _findCached(id);
      if (myRefreshed != null) return myRefreshed;
    } catch (_) {}

    // Also try browse list for open tasks.
    try {
      await fetchBrowseTasks(refresh: true);
      final refreshed = _findCached(id);
      if (refreshed != null) return refreshed;
    } catch (_) {}

    return null;
  }

  String? _lastCreatedTaskId;
  String? get lastCreatedTaskId => _lastCreatedTaskId;

  Future<bool> postTask(Map<String, dynamic> taskData) async {
    try {
      final response = await ApiService.post('/tasks', body: taskData);
      final newTaskId = _extractNewTaskId(response);
      _lastCreatedTaskId = newTaskId;
      fetchMyTasks().catchError((_) {});
      if (newTaskId != null && newTaskId.isNotEmpty) {
        _triggerNewTaskNotifications(newTaskId);
      }
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    }
  }

  String? _extractNewTaskId(dynamic response) {
    try {
      if (response is! Map) return null;
      final raw = response['task'] ?? response['data'] ?? response['result'] ?? response;
      if (raw is Map) {
        return (raw['id'] ?? raw['_id'] ?? raw['taskId'])?.toString();
      }
      return response['taskId']?.toString();
    } catch (_) {
      return null;
    }
  }

  void _triggerNewTaskNotifications(String taskId) {
    // The backend POST /api/tasks automatically dispatches skill-matched and
    // nearby notifications asynchronously in a daemon thread upon task creation.
    // Client-side redundant HTTP calls are suppressed to avoid double notifications.
  }

  bool _lastAcceptTakenByAnother = false;
  String? _lastAcceptReasonCode;
  bool get lastAcceptTakenByAnother => _lastAcceptTakenByAnother;
  String? get lastAcceptReasonCode => _lastAcceptReasonCode;

  Future<bool> acceptTask(String taskId) async {
    _lastAcceptTakenByAnother = false;
    _lastAcceptReasonCode = null;
    try {
      // Clear any stale detail cache so a previous browse-list snapshot
      // (which may lack posterPhone) cannot short-circuit getTaskDetail().
      _detailCache.remove(taskId);

      // Snapshot the poster phone AND name from the browse list NOW, before
      // the task is removed from _browseTasks after fetchMyTasks(). This
      // ensures they are available when getTaskDetail() is called from the
      // in-progress screen, even if the API detail endpoint omits them.
      final browsePhone = _findPhoneInAllLists(taskId);
      if (browsePhone != null) {
        _savePhone(taskId, browsePhone);
      }
      final browseName = _findNameInAllLists(taskId);
      if (browseName != null) {
        _saveName(taskId, browseName);
      }
      final browseTask = _browseTasks.where((t) => t.id == taskId).cast<Task?>().firstWhere(
            (_) => true,
            orElse: () => null,
          );

      final response = await ApiService.post('/tasks/$taskId/accept');
      // Immediately seed helper's live GPS into /tracking/update-location for
      // physical/on-site/delivery tasks only (Professional/Freelancer remote tasks
      // are exempt from live GPS tracking).
      final isRemoteProfessional =
          browseTask != null && Task.isFreelancerCategory(browseTask.category);
      if (!isRemoteProfessional) {
        LocationService.getAccuratePosition().then((pos) {
          if (pos != null) {
            ApiService.post('/tracking/update-location', body: {
              'taskId': int.tryParse(taskId) ?? taskId,
              'location': {
                'lat': pos.latitude,
                'lng': pos.longitude,
                'accuracy': pos.accuracy,
                'heading': pos.heading,
                'speed': pos.speed,
              },
            }).catchError((_) => <String, dynamic>{});
          }
        }).catchError((_) {});
      }
      _browseTasks.removeWhere((t) => t.id == taskId);

      if (browseTask != null) {
        final acceptedSnapshot = Task.fromJson({
          ...browseTask.toJson(),
          'status': 'accepted',
          if (browsePhone != null) 'poster_phone': browsePhone,
          if (browseName != null) 'poster_name': browseName,
        });
        _myAcceptedTasks.removeWhere((t) => t.id == taskId);
        _myAcceptedTasks.insert(0, acceptedSnapshot);
      }

      // Cache the full task returned by the accept endpoint – it may include
      // posterPhone and other details that the list endpoints omit.
      _cacheDetailFromResponse(response, taskId);

      // If the accept response didn't include a phone but we saved one above,
      // inject it into the detail cache entry now.
      if (browsePhone != null) {
        final cached = _detailCache[taskId];
        if (cached != null &&
            (cached.posterPhone == null || cached.posterPhone!.trim().isEmpty)) {
          _savePhone(taskId, browsePhone);
        }
      }

      await fetchMyTasks();
      return true;
    } on ApiException catch (e) {
      _lastAcceptTakenByAnother = e.acceptedByAnother ||
          e.reasonCode == 'already_taken';
      _lastAcceptReasonCode = e.reasonCode;
      _error = e.message;
      notifyListeners();
      return false;
    }
  }

  /// Cancel / delete a task posted by the current user.
  /// For active tasks (no helper): DELETE /tasks/:id
  /// For accepted tasks (poster cancels after helper accepted): POST /tasks/:id/poster-cancel
  Future<bool> cancelTask(String taskId, {bool hasHelper = false}) async {
    try {
      final cached = _findCached(taskId);
      final reallyHasHelper = hasHelper ||
          (cached != null &&
              (cached.helperId != null ||
                  cached.status == 'accepted' ||
                  cached.status == 'in_progress'));
      if (reallyHasHelper) {
        try {
          await ApiService.post('/tasks/$taskId/poster-cancel');
        } catch (_) {
          await ApiService.delete('/tasks/$taskId');
        }
      } else {
        await ApiService.delete('/tasks/$taskId');
      }
      clearTaskFromCache(taskId);
      return true;
    } catch (e) {
      // If error, try delete as last resort
      try {
        await ApiService.delete('/tasks/$taskId');
        clearTaskFromCache(taskId);
        return true;
      } catch (_) {}
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Map<String, dynamic>? _lastAbandonResult;
  Map<String, dynamic>? get lastAbandonResult => _lastAbandonResult;

  Future<bool> abandonTask(String taskId) async {
    try {
      _lastAbandonResult = null;
      final res = await ApiService.post('/tasks/$taskId/abandon');
      _detailCache.remove(taskId);
      if (res is Map<String, dynamic>) {
        _lastAbandonResult = res;
      } else {
        _lastAbandonResult = {'success': true};
      }
      fetchMyTasks().catchError((_) {});
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  String? _lastCompletionOtp;
  String? get lastCompletionOtp => _lastCompletionOtp;

  /// Helper submits proof for verification (Step 1 of completion flow).
  Future<bool> markCompleted(
    String taskId, {
    String? proofPath,
    String? deliverableUrl,
    String? deliverableNote,
  }) async {
    _lastCompletionOtp = null;
    try {
      final extraFields = <String, String>{
        if (deliverableUrl != null && deliverableUrl.trim().isNotEmpty)
          'deliverableUrl': deliverableUrl.trim(),
        if (deliverableNote != null && deliverableNote.trim().isNotEmpty)
          'deliverableNote': deliverableNote.trim(),
      };
      Map<String, dynamic>? resp;
      if (proofPath != null && !proofPath.startsWith('http')) {
        // Send proof image as multipart so backend can store it
        resp = await ApiService.uploadFile(
          '/tasks/$taskId/complete',
          proofPath,
          'proofImage',
          fields: extraFields.isEmpty ? null : extraFields,
        );
      } else {
        resp = await ApiService.post(
          '/tasks/$taskId/complete',
          body: extraFields.isEmpty ? null : extraFields,
        );
      }
      final rawOtp = (resp?['jobDoneOtp'] ?? resp?['job_done_otp'])?.toString().trim();
      if (rawOtp != null && rawOtp.isNotEmpty) {
        _lastCompletionOtp = rawOtp;
      }
      // Invalidate detail cache so next load gets fresh status.
      _detailCache.remove(taskId);
      fetchMyTasks(); // fire-and-forget; screen's _load() handles UI refresh
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      _error = 'Network error. Please check your connection and try again.';
      notifyListeners();
      return false;
    }
  }

  /// Freelancer Mode A: Poster requests revision on submitted deliverable before payment.
  Future<bool> requestRevision(String taskId, String note) async {
    try {
      await ApiService.post(
        '/tasks/$taskId/request-revision',
        body: {'note': note.trim()},
      );
      _detailCache.remove(taskId);
      await fetchMyTasks();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Network error. Please check your connection and try again.';
      notifyListeners();
      return false;
    }
  }

  /// Freelancer Apply Flow: Partner submits application (max 20) with pitch + portfolio.
  Future<bool> applyForTask(
    String taskId, {
    required String proposalNote,
    String? deliveryTimeline,
    String? portfolioUrl,
    List<String>? portfolioSamples,
  }) async {
    try {
      await ApiService.post(
        '/tasks/$taskId/apply',
        body: {
          'proposalNote': proposalNote.trim(),
          if (deliveryTimeline != null && deliveryTimeline.trim().isNotEmpty)
            'deliveryTimeline': deliveryTimeline.trim(),
          if (portfolioUrl != null && portfolioUrl.trim().isNotEmpty)
            'portfolioUrl': portfolioUrl.trim(),
          if (portfolioSamples != null && portfolioSamples.isNotEmpty)
            'portfolioSamples': portfolioSamples,
        },
      );
      _detailCache.remove(taskId);
      await fetchBrowseTasks(refresh: true);
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Network error. Please check your connection and try again.';
      notifyListeners();
      return false;
    }
  }

  /// Poster views applicants & their portfolios for a Freelancer task.
  Future<List<TaskApplicant>> fetchTaskApplications(String taskId) async {
    try {
      final data = await ApiService.get('/tasks/$taskId/applications');
      final list = data['applications'] as List? ?? const [];
      return list
          .whereType<Map>()
          .map((e) => TaskApplicant.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return const [];
    } catch (_) {
      return const [];
    }
  }

  /// Poster hires one selected Freelancer applicant.
  Future<bool> acceptTaskApplicant(String taskId, int applicationId) async {
    try {
      await ApiService.post('/tasks/$taskId/applications/$applicationId/accept');
      _detailCache.remove(taskId);
      await fetchMyTasks();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Network error. Please check your connection and try again.';
      notifyListeners();
      return false;
    }
  }

  /// Poster rejects a pending Freelancer applicant so a slot opens up.
  Future<bool> rejectTaskApplicant(String taskId, int applicationId) async {
    try {
      await ApiService.post('/tasks/$taskId/applications/$applicationId/reject');
      _detailCache.remove(taskId);
      await fetchMyTasks();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Network error. Please check your connection and try again.';
      notifyListeners();
      return false;
    }
  }

  Future<Map<String, dynamic>> fetchPartnerPortfolio() async {
    try {
      final data = await ApiService.get('/partner/portfolio');
      return Map<String, dynamic>.from(data as Map);
    } catch (_) {
      return const {};
    }
  }

  Future<bool> savePartnerPortfolio({
    required String bio,
    required String portfolioUrl,
    required List<String> portfolioSamples,
  }) async {
    try {
      await ApiService.post(
        '/partner/portfolio',
        body: {
          'bio': bio.trim(),
          'portfolioUrl': portfolioUrl.trim(),
          'portfolioSamples': portfolioSamples,
        },
      );
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Network error. Please check your connection and try again.';
      notifyListeners();
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> fetchMyApplications() async {
    try {
      final data = await ApiService.get('/tasks/my-applications');
      final list = data['applications'] as List? ?? const [];
      return list
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Helper confirms completion after payment is released (Step 3 of flow).
  Future<bool> finalMarkComplete(String taskId) async {
    try {
      await ApiService.post('/tasks/$taskId/mark-completed');
      // Optimistically remove from accepted list so hasActiveAcceptedTask
      // becomes false immediately — lets the helper accept a new task at once.
      _myAcceptedTasks.removeWhere((t) => t.id == taskId);
      _detailCache.remove(taskId);
      notifyListeners();
      // Sync with backend in background (don't await — let UI navigate first).
      fetchMyTasks();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    }
  }

  Future<bool> verifyTask(String taskId, String otp) async {
    try {
      await ApiService.post('/tasks/$taskId/verify', body: {'otp': otp});
      await fetchMyTasks();
      return true;
    } on ApiException catch (e) {
      _lastAcceptTakenByAnother = e.acceptedByAnother ||
          e.reasonCode == 'already_taken';
      _lastAcceptReasonCode = e.reasonCode;
      _error = e.message;
      notifyListeners();
      return false;
    }
  }

  /// Home & Repair: Partner marks job done and receives a unique 4-digit OTP.
  Future<String?> markJobDone(String taskId) async {
    try {
      final data = await ApiService.post('/tasks/$taskId/job-done');
      _detailCache.remove(taskId);
      fetchMyTasks();
      return (data?['jobDoneOtp'] ?? data?['job_done_otp'])?.toString();
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return null;
    } catch (_) {
      _error = 'Network error. Please check your connection and try again.';
      notifyListeners();
      return null;
    }
  }

  /// Home & Repair: Poster verifies the 4-digit OTP shown by Partner.
  Future<bool> verifyJobOtp(String taskId, String otp) async {
    try {
      await ApiService.post('/tasks/$taskId/verify-job-otp', body: {'otp': otp});
      _detailCache.remove(taskId);
      await fetchMyTasks();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Network error. Please check your connection and try again.';
      notifyListeners();
      return false;
    }
  }

  /// Create a Razorpay order for paying the task.
  Future<Map<String, dynamic>?> createTaskPaymentOrder(
      String taskId, double amount) async {
    try {
      final data = await ApiService.post(
        '/tasks/$taskId/create-payment-order',
        body: {'amount': amount},
      );
      if (data is Map && data['success'] == true) {
        return Map<String, dynamic>.from(data);
      }
      _error = (data is Map ? data['message']?.toString() : null) ??
          'Failed to create payment order';
      notifyListeners();
      return null;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return null;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<bool> payHelper(
    String taskId, {
    String? paymentMethod,
    String? razorpayOrderId,
    String? razorpayPaymentId,
    String? razorpaySignature,
  }) async {
    try {
      final body = <String, dynamic>{
        if (paymentMethod != null) 'paymentMethod': paymentMethod,
        if (razorpayOrderId != null) 'razorpayOrderId': razorpayOrderId,
        if (razorpayPaymentId != null) 'razorpayPaymentId': razorpayPaymentId,
        if (razorpaySignature != null) 'razorpaySignature': razorpaySignature,
      };
      await ApiService.post(
        '/tasks/$taskId/pay-helper',
        body: body.isEmpty ? null : body,
      );
      _detailCache.remove(taskId);
      await fetchMyTasks();
      return true;
    } on ApiException catch (e) {
      _lastAcceptTakenByAnother = e.acceptedByAnother ||
          e.reasonCode == 'already_taken';
      _lastAcceptReasonCode = e.reasonCode;
      _error = e.message;
      notifyListeners();
      return false;
    }
  }

  Future<Map<String, dynamic>?> verifyPhotographyStage1Otp(
      String taskId, String otp) async {
    try {
      final tid = int.tryParse(taskId);
      if (tid == null) {
        _error = 'Invalid task ID';
        notifyListeners();
        return null;
      }
      final res = await ApiService.post(
        '/tasks/$tid/photography/stage1-verify',
        body: {'otp': otp},
      );
      _detailCache.remove(taskId);
      await fetchMyTasks();
      return res is Map<String, dynamic>
          ? res
          : Map<String, dynamic>.from(res as Map);
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return null;
    } catch (e) {
      _error = 'Network error. Please check your connection and try again.';
      notifyListeners();
      return null;
    }
  }

  /// Appends a Care Services milestone update (Partner or Poster) and refreshes task state.
  Future<bool> addCareLog(
    String taskId, {
    required String label,
    String? note,
  }) async {
    try {
      final tid = int.tryParse(taskId);
      if (tid == null) return false;
      await ApiService.post(
        '/tasks/$tid/care-log',
        body: {
          'label': label,
          if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
        },
      );
      _detailCache.remove(taskId);
      await getTaskDetail(taskId, forceRefresh: true);
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Triggers an urgent Care Services SOS alert for the active task.
  Future<Map<String, dynamic>?> triggerCareSos(
    String taskId, {
    String? reason,
  }) async {
    try {
      final tid = int.tryParse(taskId);
      if (tid == null) return null;
      final res = await ApiService.post(
        '/tasks/$tid/care-sos',
        body: {
          if (reason != null && reason.trim().isNotEmpty)
            'reason': reason.trim(),
        },
      );
      _detailCache.remove(taskId);
      await getTaskDetail(taskId, forceRefresh: true);
      return res is Map<String, dynamic>
          ? res
          : Map<String, dynamic>.from(res as Map);
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> submitPhotographyGallery(
    String taskId, {
    required String galleryLink,
    String? proofPath,
  }) async {
    try {
      if (proofPath != null &&
          proofPath.trim().isNotEmpty &&
          !proofPath.startsWith('http')) {
        await ApiService.uploadFile(
          '/tasks/$taskId/photography/submit-gallery',
          proofPath,
          'proofImage',
          fields: {'galleryLink': galleryLink},
        );
      } else {
        await ApiService.post(
          '/tasks/$taskId/photography/submit-gallery',
          body: {'galleryLink': galleryLink},
        );
      }
      _detailCache.remove(taskId);
      fetchMyTasks();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Network error. Please check your connection and try again.';
      notifyListeners();
      return false;
    }
  }

  Future<List<String>> fetchTaskProofs(String taskId) async {
    try {
      final data = await ApiService.get('/tasks/$taskId/proofs');
      if (data == null) return [];
      final list = data is List ? data : (data['proofs'] as List? ?? []);
      return list.map((e) => e.toString()).toList();
    } catch (_) {
      return [];
    }
  }

  Future<bool> rateTask(String taskId, double rating, String? comment) async {
    try {
      await ApiService.post('/tasks/$taskId/rate', body: {
        'rating': rating,
        if (comment != null) 'comment': comment,
      });
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    }
  }

  Future<bool> updateTask(String taskId, Map<String, dynamic> data) async {
    try {
      await ApiService.put('/tasks/$taskId', body: data);
      _detailCache.remove(taskId);
      await fetchMyTasks();
      return true;
    } on ApiException catch (e) {
      _lastAcceptTakenByAnother = e.acceptedByAnother ||
          e.reasonCode == 'already_taken';
      _lastAcceptReasonCode = e.reasonCode;
      _error = e.message;
      notifyListeners();
      return false;
    }
  }

  Future<bool> deleteTask(String taskId) async {
    try {
      await ApiService.delete('/tasks/$taskId');
      _myPostedTasks.removeWhere((t) => t.id == taskId);
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    }
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }
}
