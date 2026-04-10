import 'package:flutter/foundation.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/customer_service.dart';
import '../services/collection_service.dart';
import '../services/offline_queue_service.dart';

class AppProvider extends ChangeNotifier {
  final _authService = AuthService();
  final _customerService = CustomerService();
  final _collectionService = CollectionService();
  final _offlineQueue = OfflineQueueService();

  // Auth state
  UserModel? _currentUser;
  UserModel? get currentUser => _currentUser;
  bool get isLoggedIn => _currentUser != null;

  // Customer list
  List<CustomerModel> _customers = [];
  List<CustomerModel> get customers => _customers;

  // Offline queue count
  int _pendingCount = 0;
  int get pendingCount => _pendingCount;

  // Loading states
  bool _isLoading = false;
  bool get isLoading => _isLoading;

  String? _error;
  String? get error => _error;

  void _setLoading(bool v) {
    _isLoading = v;
    notifyListeners();
  }

  void _setError(String? msg) {
    _error = msg;
    notifyListeners();
  }

  // ─── Auth ─────────────────────────────────────

  Future<bool> tryAutoLogin() async {
    final user = await _authService.getStoredUser();
    if (user != null) {
      _currentUser = user;
      notifyListeners();
      await refreshPendingCount();
      return true;
    }
    return false;
  }

  Future<void> login(String username, String password) async {
    _setLoading(true);
    _setError(null);
    try {
      final result = await _authService.login(username, password);
      _currentUser = result['user'] as UserModel;
      await refreshPendingCount();
      notifyListeners();
    } finally {
      _setLoading(false);
    }
  }

  Future<void> logout() async {
    await _authService.logout();
    _currentUser = null;
    _customers = [];
    _pendingCount = 0;
    notifyListeners();
  }

  // ─── Customers ────────────────────────────────

  Future<void> loadCustomers({String? status}) async {
    _setLoading(true);
    _setError(null);
    try {
      _customers = await _customerService.getCustomers(status: status);
      notifyListeners();
    } catch (e) {
      _setError(e.toString());
    } finally {
      _setLoading(false);
    }
  }

  // ─── Collection ───────────────────────────────

  Future<bool> submitCollection({
    required int customerId,
    required String status,
    String? notes,
    double? gpsLat,
    double? gpsLng,
    bool offlineFallback = true,
  }) async {
    _setLoading(true);
    try {
      await _collectionService.submitCollection(
        customerId: customerId,
        status: status,
        notes: notes,
        gpsLat: gpsLat,
        gpsLng: gpsLng,
        timestamp: DateTime.now(),
      );
      await loadCustomers();
      return true;
    } catch (e) {
      if (offlineFallback) {
        await _offlineQueue.enqueue(
          customerId: customerId,
          status: status,
          notes: notes,
          gpsLat: gpsLat,
          gpsLng: gpsLng,
          timestamp: DateTime.now(),
        );
        await refreshPendingCount();
        return true;
      }
      _setError(e.toString());
      return false;
    } finally {
      _setLoading(false);
    }
  }

  Future<Map<String, dynamic>> syncOfflineQueue() async {
    _setLoading(true);
    try {
      final items = await _offlineQueue.getPendingItems();
      if (items.isEmpty) return {'synced_count': 0, 'error_count': 0};

      final payload = _offlineQueue.toApiPayload(items);
      final result = await _collectionService.syncOfflineQueue(payload);

      if ((result['synced_count'] as int) > 0) {
        await _offlineQueue.clearAll();
        await refreshPendingCount();
        await loadCustomers();
      }
      return result;
    } finally {
      _setLoading(false);
    }
  }

  Future<void> refreshPendingCount() async {
    _pendingCount = await _offlineQueue.getPendingCount();
    notifyListeners();
  }

  CollectionService get collectionService => _collectionService;
}
