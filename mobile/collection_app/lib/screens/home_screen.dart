import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import '../providers/app_provider.dart';
import '../core/constants.dart';
import '../models/models.dart';
import '../widgets/customer_card.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String? _selectedStatus;
  final _searchCtrl = TextEditingController();
  List<CustomerModel> _filtered = [];

  final _statusFilters = [
    null,
    'belum',
    'janji_bayar',
    'bayar',
    'tidak_ketemu',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AppProvider>().loadCustomers().then((_) => _applyFilter());
    });
    _searchCtrl.addListener(_applyFilter);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _applyFilter() {
    final provider = context.read<AppProvider>();
    final query = _searchCtrl.text.toLowerCase();
    setState(() {
      _filtered = provider.customers.where((c) {
        if (_selectedStatus != null && c.status != _selectedStatus) return false;
        if (query.isNotEmpty &&
            !c.name.toLowerCase().contains(query) &&
            !(c.phone?.contains(query) ?? false)) {
          return false;
        }
        return true;
      }).toList();
    });
  }

  Future<void> _syncOffline() async {
    final provider = context.read<AppProvider>();
    try {
      final result = await provider.syncOfflineQueue();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '✓ Sync selesai: ${result['synced_count']} berhasil, ${result['error_count']} gagal'),
          backgroundColor: AppColors.secondary,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Gagal sync. Pastikan koneksi aktif.'),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();

    // Reapply filter whenever customer list updates
    WidgetsBinding.instance.addPostFrameCallback((_) => _applyFilter());

    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Collection P2P',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Text(
              provider.currentUser?.name ?? '',
              style:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w400),
            ),
          ],
        ),
        actions: [
          // Offline sync badge
          if (provider.pendingCount > 0)
            IconButton(
              icon: Badge(
                label: Text('${provider.pendingCount}'),
                child: const Icon(Icons.cloud_upload_outlined),
              ),
              tooltip: 'Sync ${provider.pendingCount} data offline',
              onPressed: _syncOffline,
            ),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () async {
              await provider.logout();
              if (mounted) {
                Navigator.pushReplacementNamed(context, '/login');
              }
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Stats summary bar
          Container(
            color: AppColors.primary,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: _StatsRow(customers: provider.customers),
          ),

          // Search + filter
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Cari nama / telepon...',
                    prefixIcon: const Icon(Icons.search),
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: Colors.grey.shade300),
                    ),
                    filled: true,
                    fillColor: AppColors.surface,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 34,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: _statusFilters.map((s) {
                      final isSelected = _selectedStatus == s;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FilterChip(
                          label: Text(
                            s == null ? 'Semua' : AppColors.statusLabel(s),
                            style: TextStyle(
                              fontSize: 12,
                              color: isSelected
                                  ? Colors.white
                                  : AppColors.textPrimary,
                            ),
                          ),
                          selected: isSelected,
                          selectedColor:
                              s == null ? AppColors.primary : AppColors.statusColor(s ?? ''),
                          backgroundColor: Colors.grey.shade100,
                          showCheckmark: false,
                          onSelected: (_) {
                            setState(() => _selectedStatus = s);
                            _applyFilter();
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),

          // List
          Expanded(
            child: provider.isLoading && provider.customers.isEmpty
                ? const Center(
                    child: SpinKitFadingCircle(
                        color: AppColors.primary, size: 48))
                : _filtered.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.people_outline,
                                size: 64, color: Colors.grey.shade300),
                            const SizedBox(height: 12),
                            Text(
                              provider.customers.isEmpty
                                  ? 'Belum ada customer'
                                  : 'Tidak ada hasil',
                              style: TextStyle(color: Colors.grey.shade500),
                            ),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: () => context.read<AppProvider>().loadCustomers(),
                        color: AppColors.primary,
                        child: ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: _filtered.length,
                          itemBuilder: (ctx, i) => CustomerCard(
                            customer: _filtered[i],
                            onTap: () => Navigator.pushNamed(
                              context,
                              '/customer-detail',
                              arguments: _filtered[i],
                            ).then((_) => context.read<AppProvider>().loadCustomers()),
                          ),
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

class _StatsRow extends StatelessWidget {
  final List<CustomerModel> customers;
  const _StatsRow({required this.customers});

  @override
  Widget build(BuildContext context) {
    final total = customers.length;
    final bayar = customers.where((c) => c.status == 'bayar').length;
    final janji = customers.where((c) => c.status == 'janji_bayar').length;
    final belum = customers.where((c) => c.status == 'belum').length;

    return Row(
      children: [
        _Stat(label: 'Total', value: '$total', color: Colors.white),
        _Stat(label: 'Bayar', value: '$bayar', color: const Color(0xFF6EE7B7)),
        _Stat(label: 'Janji', value: '$janji', color: const Color(0xFFFCD34D)),
        _Stat(label: 'Belum', value: '$belum', color: const Color(0xFFFCA5A5)),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  final String label, value;
  final Color color;
  const _Stat(
      {required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(value,
              style: TextStyle(
                  color: color, fontSize: 22, fontWeight: FontWeight.bold)),
          Text(label,
              style: TextStyle(
                  color: color.withOpacity(0.8), fontSize: 11)),
        ],
      ),
    );
  }
}
