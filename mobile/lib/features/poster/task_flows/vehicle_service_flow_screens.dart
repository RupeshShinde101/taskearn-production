import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:provider/provider.dart';
import '../../partner/services/partner_api_service.dart';
import '../../../shared/models/task.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../shared/providers/task_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/task_validation.dart';
import '../widgets/confirm_post_task_dialog.dart';
import '../../../shared/widgets/profile_mode_switch_dialog.dart';
import '../widgets/task_posted_success_dialog.dart';

const _kCobalt = Color(0xFF2563EB);
const _kNavy = Color(0xFF0F172A);
const _kSub = Color(0xFF64748B);
const _kStoneBg = Color(0xFFF2F0EF);

/// Step 2: Select Vehicle Type — Bento 3D UI.
class VehicleServiceTypeScreen extends StatefulWidget {
  final TaskCategory category;
  final String fullAddress, rawAddress, flat, area;
  final LatLng location;
  final String? initialTitle;

  const VehicleServiceTypeScreen({
    super.key,
    required this.category,
    required this.fullAddress,
    required this.rawAddress,
    required this.flat,
    required this.area,
    required this.location,
    this.initialTitle,
  });

  @override
  State<VehicleServiceTypeScreen> createState() =>
      _VehicleServiceTypeScreenState();
}

class _VehicleServiceTypeScreenState extends State<VehicleServiceTypeScreen> {
  String _type = 'bike';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: _kNavy),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Select Vehicle Type',
            style: TextStyle(
                fontSize: 18, fontWeight: FontWeight.w800, color: _kNavy)),
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline_rounded, color: _kSub),
            onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                  content: Text(
                      'Select Bike, Scooty, or Car to view matching brands & garage services.')),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.location_on_rounded,
                            size: 16, color: _kCobalt),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(widget.fullAddress,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: _kNavy)),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.keyboard_arrow_down_rounded,
                            size: 16, color: _kSub),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text('Which vehicle needs servicing?',
                    style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: _kNavy)),
                const SizedBox(height: 4),
                const Text(
                    'Choose Bike, Scooty, or Car to see matching brands and garage services.',
                    style: TextStyle(fontSize: 13, color: _kSub)),
                const SizedBox(height: 18),
                _vehicleCard(
                  id: 'bike',
                  title: 'Bike',
                  sub: 'Motorcycles, sports bikes & commuters',
                  visual: Image.asset('assets/images/vehicle_motorcycle_3d.png',
                      width: 84,
                      height: 64,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Icon(
                          Icons.two_wheeler_rounded,
                          size: 48,
                          color: _kCobalt)),
                ),
                _vehicleCard(
                  id: 'scooty',
                  title: 'Scooty',
                  sub: 'Gearless scooters & electric 2-wheelers',
                  visual: Image.asset(
                      'assets/images/popup_delivery_scooter_3d.png',
                      width: 84,
                      height: 64,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Icon(
                          Icons.moped_rounded,
                          size: 48,
                          color: Color(0xFFEA580C))),
                ),
                _vehicleCard(
                  id: 'car',
                  title: 'Car',
                  sub: 'Hatchbacks, sedans, SUVs & MPVs',
                  visual: Image.asset('assets/images/vehicle_car_3d.png',
                      width: 84,
                      height: 64,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => SizedBox(
                            width: 84,
                            height: 64,
                            child: CustomPaint(painter: _Car3DPainter()),
                          )),
                ),
              ],
            ),
          ),
          _BottomCta(
            label: 'Continue',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => VehicleBrandScreen(
                  category: widget.category,
                  fullAddress: widget.fullAddress,
                  rawAddress: widget.rawAddress,
                  flat: widget.flat,
                  area: widget.area,
                  location: widget.location,
                  vehicleType: _type,
                  initialTitle: widget.initialTitle,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _vehicleCard({
    required String id,
    required String title,
    required String sub,
    required Widget visual,
  }) {
    final sel = _type == id;
    return GestureDetector(
      onTap: () => setState(() => _type = id),
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(12, 14, 14, 14),
        decoration: BoxDecoration(
          color: sel ? const Color(0xFFEFF6FF) : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
              color: sel ? _kCobalt : const Color(0xFFE2E8F0),
              width: sel ? 1.8 : 1.1),
          boxShadow: const [
            BoxShadow(
                color: Color(0x0A000000), blurRadius: 10, offset: Offset(0, 3)),
          ],
        ),
        child: Row(
          children: [
            visual,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(title,
                            style: const TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: _kNavy)),
                      ),
                      if (sel)
                        const Icon(Icons.check_circle_rounded,
                            color: _kCobalt, size: 22),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(sub,
                      style: const TextStyle(fontSize: 12.5, color: _kSub)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Step 3: Select Brand — with custom vector Brand Logo emblems.
class VehicleBrandScreen extends StatefulWidget {
  final TaskCategory category;
  final String fullAddress, rawAddress, flat, area, vehicleType;
  final LatLng location;
  final String? initialTitle;

  const VehicleBrandScreen({
    super.key,
    required this.category,
    required this.fullAddress,
    required this.rawAddress,
    required this.flat,
    required this.area,
    required this.location,
    required this.vehicleType,
    this.initialTitle,
  });

  @override
  State<VehicleBrandScreen> createState() => _VehicleBrandScreenState();
}

class _VehicleBrandScreenState extends State<VehicleBrandScreen> {
  static const _brandsByType = <String, List<String>>{
    'bike': [
      'Honda',
      'Hero',
      'Bajaj',
      'TVS',
      'Royal Enfield',
      'Yamaha',
      'Suzuki',
      'KTM',
      'Kawasaki',
      'Jawa / Yezdi',
      'Other',
    ],
    'scooty': [
      'Honda',
      'TVS',
      'Suzuki',
      'Ola Electric',
      'Ather Energy',
      'Bajaj Chetak',
      'Hero',
      'Yamaha',
      'Vespa',
      'Other',
    ],
    'car': [
      'Maruti Suzuki',
      'Hyundai',
      'Tata',
      'Mahindra',
      'Kia',
      'Honda',
      'Toyota',
      'Volkswagen',
      'Skoda',
      'MG',
      'Renault',
      'Other',
    ],
  };

  late String _brand;
  String _q = '';
  final _customCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _brand = (_brandsByType[widget.vehicleType] ?? const ['Other']).first;
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  void _next() {
    var brand = _brand;
    if (brand == 'Other') {
      brand = _customCtrl.text.trim();
      if (brand.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Please enter your vehicle brand.'),
            backgroundColor: AppColors.danger));
        return;
      }
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VehicleModelScreen(
          category: widget.category,
          fullAddress: widget.fullAddress,
          rawAddress: widget.rawAddress,
          flat: widget.flat,
          area: widget.area,
          location: widget.location,
          vehicleType: widget.vehicleType,
          brand: brand,
          initialTitle: widget.initialTitle,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = _brandsByType[widget.vehicleType] ?? const ['Other'];
    final list = _q.trim().isEmpty
        ? all
        : all
            .where((b) => b.toLowerCase().contains(_q.trim().toLowerCase()))
            .toList();
    final vTitle = _cap(widget.vehicleType);

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded,
              color: _kNavy, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text('Select $vTitle Brand',
            style: const TextStyle(
                fontSize: 18, fontWeight: FontWeight.w800, color: _kNavy)),
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: const BoxDecoration(
              border: Border(
                  top: BorderSide(color: Color(0xFFF1F5F9)),
                  bottom: BorderSide(color: Color(0xFFF1F5F9))),
            ),
            child: Row(
              children: [
                const Icon(Icons.location_on_rounded,
                    size: 16, color: _kCobalt),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(widget.fullAddress,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: _kNavy)),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.keyboard_arrow_down_rounded,
                    size: 16, color: _kSub),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              children: [
                TextField(
                  onChanged: (v) => setState(() => _q = v),
                  decoration: _searchDeco('Search $vTitle brand...'),
                ),
                const SizedBox(height: 14),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 2.35,
                  ),
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final b = list[i];
                    final sel = _brand == b;
                    return GestureDetector(
                      onTap: () => setState(() => _brand = b),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: sel ? const Color(0xFFEFF6FF) : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: sel ? _kCobalt : const Color(0xFFE2E8F0),
                              width: sel ? 1.8 : 1.1),
                        ),
                        child: Row(
                          children: [
                            _BrandLogoBadge(brand: b, selected: sel),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(b,
                                  maxLines: 2,
                                  softWrap: true,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: _kNavy)),
                            ),
                            if (sel)
                              const Icon(Icons.check_circle_rounded,
                                  color: _kCobalt, size: 18),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                if (_brand == 'Other') ...[
                  const SizedBox(height: 14),
                  TextField(
                    controller: _customCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: _inputDeco('Enter $vTitle Brand *',
                        hint: 'e.g., Triumph / Citroen'),
                  ),
                ],
              ],
            ),
          ),
          _BottomCta(label: 'Continue to Model', onPressed: _next),
        ],
      ),
    );
  }
}

/// Step 4: Select Vehicle Model.
class VehicleModelScreen extends StatefulWidget {
  final TaskCategory category;
  final String fullAddress, rawAddress, flat, area, vehicleType, brand;
  final LatLng location;
  final String? initialTitle;

  const VehicleModelScreen({
    super.key,
    required this.category,
    required this.fullAddress,
    required this.rawAddress,
    required this.flat,
    required this.area,
    required this.location,
    required this.vehicleType,
    required this.brand,
    this.initialTitle,
  });

  @override
  State<VehicleModelScreen> createState() => _VehicleModelScreenState();
}

class _VehicleModelScreenState extends State<VehicleModelScreen> {
  static const _models = <String, Map<String, List<String>>>{
    'bike': {
      'Honda': ['Shine 125', 'SP 125', 'Unicorn', 'Hornet 2.0', 'CB350', 'Livo', 'Other'],
      'Hero': ['Splendor+', 'HF Deluxe', 'Passion Pro', 'Glamour', 'Xtreme 160R', 'Xpulse 200', 'Other'],
      'Bajaj': ['Pulsar 150', 'Pulsar NS200', 'Pulsar N160', 'Platina', 'CT 110', 'Dominar 400', 'Other'],
      'TVS': ['Apache RTR 160', 'Apache RTR 200', 'Raider 125', 'Radeon', 'Ronin', 'Other'],
      'Royal Enfield': ['Classic 350', 'Bullet 350', 'Hunter 350', 'Meteor 350', 'Himalayan', 'Other'],
      'Yamaha': ['FZ-S', 'MT-15', 'R15', 'FZ-X', 'Other'],
      'Suzuki': ['Gixxer', 'Gixxer SF', 'V-Strom SX', 'Other'],
      'KTM': ['Duke 200', 'Duke 250', 'Duke 390', 'RC 200', 'Adventure 390', 'Other'],
    },
    'scooty': {
      'Honda': ['Activa 6G', 'Activa 125', 'Dio', 'Grazia', 'Other'],
      'TVS': ['Jupiter', 'Jupiter 125', 'Ntorq 125', 'iQube Electric', 'Scooty Pep+', 'Other'],
      'Suzuki': ['Access 125', 'Burgman Street', 'Avenis', 'Other'],
      'Ola Electric': ['S1 Pro', 'S1 Air', 'S1 X', 'Other'],
      'Ather Energy': ['450X', '450S', 'Rizta', 'Other'],
      'Bajaj Chetak': ['Chetak Urbane', 'Chetak Premium', 'Other'],
      'Hero': ['Destini 125', 'Pleasure+', 'Xoom', 'Other'],
      'Yamaha': ['Fascino 125', 'RayZR 125', 'Other'],
    },
    'car': {
      'Maruti Suzuki': ['Swift', 'Baleno', 'WagonR', 'Dzire', 'Brezza', 'Ertiga', 'Alto K10', 'Fronx', 'Other'],
      'Hyundai': ['i20', 'Grand i10 Nios', 'Creta', 'Venue', 'Verna', 'Aura', 'Other'],
      'Tata': ['Nexon', 'Punch', 'Altroz', 'Tiago', 'Harrier', 'Safari', 'Other'],
      'Mahindra': ['XUV700', 'Scorpio-N', 'Thar', 'XUV 3XO', 'Bolero', 'Other'],
      'Kia': ['Seltos', 'Sonet', 'Carens', 'Other'],
      'Honda': ['City', 'Amaze', 'Elevate', 'Other'],
      'Toyota': ['Innova Crysta', 'Hyryder', 'Glanza', 'Fortuner', 'Other'],
    },
  };

  late String _model;
  String _q = '';
  final _customCtrl = TextEditingController();

  List<String> get _brandModels =>
      _models[widget.vehicleType]?[widget.brand] ??
      const ['Standard Model', 'Base Variant', 'Top Variant', 'Other'];

  @override
  void initState() {
    super.initState();
    _model = _brandModels.first;
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  void _next() {
    var m = _model;
    if (m == 'Other') {
      m = _customCtrl.text.trim();
      if (m.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Please enter your vehicle model.'),
            backgroundColor: AppColors.danger));
        return;
      }
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VehicleBookServiceScreen(
          category: widget.category,
          fullAddress: widget.fullAddress,
          rawAddress: widget.rawAddress,
          flat: widget.flat,
          area: widget.area,
          location: widget.location,
          vehicleType: widget.vehicleType,
          brand: '${widget.brand} ($m)',
          initialTitle: widget.initialTitle,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _q.trim().isEmpty
        ? _brandModels
        : _brandModels
            .where((m) => m.toLowerCase().contains(_q.trim().toLowerCase()))
            .toList();
    final vIcon = widget.vehicleType == 'car'
        ? Icons.directions_car_rounded
        : (widget.vehicleType == 'scooty'
            ? Icons.moped_rounded
            : Icons.two_wheeler_rounded);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              padding: const EdgeInsets.fromLTRB(12, 12, 14, 14),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF4FB),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        icon: const Icon(Icons.arrow_back_ios_new_rounded,
                            color: _kNavy, size: 20),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _BrandLogoBadge(brand: widget.brand, selected: true),
                            const SizedBox(width: 6),
                            Text('${_cap(widget.vehicleType)} • ${widget.brand}',
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: _kNavy)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text('Workmate4u',
                      style: TextStyle(fontSize: 12, color: _kSub)),
                  Text('Select ${widget.brand} Model',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          color: _kNavy)),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                children: [
                  TextField(
                    onChanged: (v) => setState(() => _q = v),
                    decoration: _searchDeco('Search ${widget.brand} model...'),
                  ),
                  const SizedBox(height: 14),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 2.1,
                    ),
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final m = list[i];
                      final sel = _model == m;
                      return GestureDetector(
                        onTap: () => setState(() => _model = m),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: sel ? const Color(0xFFEFF6FF) : Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                                color: sel ? _kCobalt : const Color(0xFFE2E8F0),
                                width: sel ? 1.8 : 1.1),
                            boxShadow: const [
                              BoxShadow(
                                  color: Color(0x070F172A),
                                  blurRadius: 8,
                                  offset: Offset(0, 3)),
                            ],
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: sel
                                      ? const Color(0xFFDBEAFE)
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(vIcon,
                                    size: 18, color: sel ? _kCobalt : _kSub),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(m,
                                    maxLines: 2,
                                    softWrap: true,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: sel ? _kCobalt : _kNavy)),
                              ),
                              if (sel)
                                const Icon(Icons.check_circle_rounded,
                                    color: _kCobalt, size: 18),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  if (_model == 'Other') ...[
                    const SizedBox(height: 14),
                    TextField(
                      controller: _customCtrl,
                      textCapitalization: TextCapitalization.words,
                      decoration: _inputDeco('Enter Model Name *',
                          hint: 'e.g., CB350 RS / Swift ZXi'),
                    ),
                  ],
                ],
              ),
            ),
            _BottomCta(label: 'Continue to Services', onPressed: _next),
          ],
        ),
      ),
    );
  }
}

/// Step 5: Book Service — Aesthetic Arrival Slot (Urgent / Schedule Time Slot) + Service Grid.
class VehicleBookServiceScreen extends StatefulWidget {
  final TaskCategory category;
  final String fullAddress, rawAddress, flat, area, vehicleType, brand;
  final LatLng location;
  final String? initialTitle;

  const VehicleBookServiceScreen({
    super.key,
    required this.category,
    required this.fullAddress,
    required this.rawAddress,
    required this.flat,
    required this.area,
    required this.location,
    required this.vehicleType,
    required this.brand,
    this.initialTitle,
  });

  @override
  State<VehicleBookServiceScreen> createState() =>
      _VehicleBookServiceScreenState();
}

class _VehicleBookServiceScreenState extends State<VehicleBookServiceScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _catalog = [];
  final Set<int> _picked = {};
  String _materialOption = 'partner_brings'; // 'poster_provides' | 'partner_brings'

  @override
  void initState() {
    super.initState();
    PartnerApiService.getPosterGarageCatalog(vehicleType: widget.vehicleType)
        .then((items) {
      if (!mounted) return;
      setState(() {
        _catalog = items;
        if (items.isNotEmpty) _picked.add(0);
        _loading = false;
      });
    });
  }

  double _priceAt(int i) =>
      double.tryParse(
          (_catalog[i]['default_price'] ?? _catalog[i]['price'] ?? 0)
              .toString()) ??
      0;

  double get _subtotal => _picked.fold(0, (s, i) => s + _priceAt(i));

  void _next() {
    if (_picked.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Select at least one service to continue.'),
          backgroundColor: AppColors.danger));
      return;
    }
    final services = _picked
        .map((i) => {
              'name': _catalog[i]['name'].toString(),
              'unit': (_catalog[i]['unit'] ?? '1 service').toString(),
              'price': _priceAt(i),
              'quantity': 1,
              'lineTotal': _priceAt(i),
            })
        .toList();

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VehicleBookSlotScreen(
          category: widget.category,
          fullAddress: widget.fullAddress,
          rawAddress: widget.rawAddress,
          flat: widget.flat,
          area: widget.area,
          location: widget.location,
          vehicleType: widget.vehicleType,
          brand: widget.brand,
          selectedServices: services,
          materialOption: _materialOption,
          initialTitle: widget.initialTitle,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              padding: const EdgeInsets.fromLTRB(12, 12, 14, 14),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF4FB),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        icon: const Icon(Icons.arrow_back_ios_new_rounded,
                            color: _kNavy, size: 20),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFFCBD5E1)),
                          ),
                          child: Text(
                              '${_cap(widget.vehicleType)} • ${widget.brand}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: _kNavy)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text('Workmate4u',
                      style: TextStyle(fontSize: 12, color: _kSub)),
                  const Text('Book Service',
                      style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: _kNavy)),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                      children: [
                        const Text('Select Services',
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: _kNavy)),
                        const SizedBox(height: 10),
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: 0.94,
                          ),
                          itemCount: _catalog.length,
                          itemBuilder: (_, i) {
                            final sel = _picked.contains(i);
                            final nm = _catalog[i]['name'].toString();
                            return GestureDetector(
                              onTap: () => setState(() =>
                                  sel ? _picked.remove(i) : _picked.add(i)),
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: sel
                                      ? const Color(0xFFEFF6FF)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: sel
                                        ? _kCobalt
                                        : const Color(0xFFE2E8F0),
                                    width: sel ? 1.8 : 1.1,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Image.asset(
                                          _serviceAsset(nm),
                                          width: 48,
                                          height: 48,
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, __, ___) =>
                                              SizedBox(
                                            width: 48,
                                            height: 48,
                                            child: CustomPaint(
                                              painter:
                                                  _ServiceIllustrationPainter(
                                                      nm),
                                            ),
                                          ),
                                        ),
                                        Icon(
                                          sel
                                              ? Icons.check_box_rounded
                                              : Icons
                                                  .check_box_outline_blank_rounded,
                                          size: 22,
                                          color: sel
                                              ? _kCobalt
                                              : const Color(0xFFCBD5E1),
                                        ),
                                      ],
                                    ),
                                    const Spacer(),
                                    Text(nm,
                                        maxLines: 3,
                                        softWrap: true,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 12.5,
                                            height: 1.25,
                                            fontWeight: FontWeight.w700,
                                            color: _kNavy)),
                                    const SizedBox(height: 5),
                                    Text('₹${_priceAt(i).toStringAsFixed(0)}',
                                        style: const TextStyle(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w800,
                                            color: _kNavy)),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 16),
                        // Spare Parts & Material Checkboxes + Note (no text cropping)
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Spare Parts & Material',
                                  style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: _kNavy)),
                              const SizedBox(height: 8),
                              _materialCheckbox(
                                id: 'poster_provides',
                                label:
                                    'I will provide the material / spare parts',
                              ),
                              const SizedBox(height: 6),
                              _materialCheckbox(
                                id: 'partner_brings',
                                label:
                                    'Partner needs to bring material / spare parts',
                              ),
                              const SizedBox(height: 10),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFFBEB),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                      color: const Color(0xFFFDE68A)),
                                ),
                                child: const Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(Icons.info_outline_rounded,
                                        size: 16, color: Color(0xFFB45309)),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Note: Spare parts or additional material will be billed separately on-site, or provided by you.',
                                        softWrap: true,
                                        style: TextStyle(
                                            fontSize: 12,
                                            height: 1.35,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF92400E)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              color: Colors.white,
              child: SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton(
                  onPressed: _next,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kCobalt,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                          'Continue • ₹${_subtotal.toStringAsFixed(0)}',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800)),
                      const SizedBox(width: 8),
                      const Icon(Icons.arrow_forward_rounded, size: 18),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _materialCheckbox({required String id, required String label}) {
    final sel = _materialOption == id;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => setState(() => _materialOption = id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: sel ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: sel ? _kCobalt : const Color(0xFFE2E8F0),
              width: sel ? 1.6 : 1.1),
        ),
        child: Row(
          children: [
            Icon(
              sel
                  ? Icons.check_box_rounded
                  : Icons.check_box_outline_blank_rounded,
              size: 20,
              color: sel ? _kCobalt : const Color(0xFF94A3B8),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(label,
                  softWrap: true,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: sel ? _kCobalt : _kNavy)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Step 6: Book Time Slot + Price Breakdown -> Confirmation Popup.
class VehicleBookSlotScreen extends StatefulWidget {
  final TaskCategory category;
  final String fullAddress, rawAddress, flat, area, vehicleType, brand, materialOption;
  final LatLng location;
  final List<Map<String, dynamic>> selectedServices;
  final String? initialTitle;

  const VehicleBookSlotScreen({
    super.key,
    required this.category,
    required this.fullAddress,
    required this.rawAddress,
    required this.flat,
    required this.area,
    required this.location,
    required this.vehicleType,
    required this.brand,
    required this.selectedServices,
    this.materialOption = 'partner_brings',
    this.initialTitle,
  });

  @override
  State<VehicleBookSlotScreen> createState() => _VehicleBookSlotScreenState();
}

class _VehicleBookSlotScreenState extends State<VehicleBookSlotScreen> {
  static const _urgentFeeVal = 99.0;
  static const _slots = [
    '09:00 AM - 12:00 PM',
    '12:00 PM - 04:00 PM',
    '04:00 PM - 08:00 PM',
  ];

  String? _slotType; // 'urgent' or 'time_slot'
  bool _slotExpanded = true;
  String _day = 'Today';
  String _timeSlot = _slots.first;
  bool _submitting = false;

  double get _sub => widget.selectedServices
      .fold(0, (s, it) => s + ((it['price'] as num?)?.toDouble() ?? 0));
  double get _urgentFee => _slotType == 'urgent' ? _urgentFeeVal : 0;
  double get _budget => _sub + _urgentFee;
  double get _total => _budget + Task.posterPlatformFeeFlat;
  String get _vLabel => _cap(widget.vehicleType);
  String get _slotLabel => _slotType == 'urgent'
      ? 'Urgent (Priority 45 min)'
      : '$_day • $_timeSlot';

  String get _title {
    final first = widget.selectedServices.isNotEmpty
        ? widget.selectedServices.first['name'].toString()
        : 'Vehicle Service';
    final extra = widget.selectedServices.length > 1
        ? ' +${widget.selectedServices.length - 1} more'
        : '';
    return '$_vLabel (${widget.brand}): $first$extra';
  }

  Future<void> _confirmAndPost() async {
    if (_submitting) return;
    if (_slotType == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Please select Urgent Dispatch or Schedule Time Slot.'),
          backgroundColor: AppColors.danger));
      return;
    }
    final ok = await ConfirmPostTaskDialog.show(
      context,
      totalText: '₹${_total.toInt()}',
      rows: [
        MapEntry('Service', '$_vLabel • ${widget.brand}'),
        MapEntry('Arrival', _slotLabel),
        MapEntry('Location', widget.fullAddress),
        MapEntry(
          'Spare Parts',
          widget.materialOption == 'poster_provides'
              ? 'Provided by you'
              : 'Partner brings (on-site)',
        ),
      ],
    );
    if (ok == true && mounted) await _submit();
  }

  Future<void> _submit() async {
    final servicesText = widget.selectedServices
        .map((s) => '${s['name']} (₹${(s['price'] as num).toInt()})')
        .join(', ');
    final matText = widget.materialOption == 'poster_provides'
        ? 'Poster will provide material / spare parts'
        : 'Partner needs to bring material (billed separately on-site)';
    final desc = [
      '• Vehicle Type: $_vLabel',
      '• Brand: ${widget.brand}',
      '• Services: $servicesText',
      '• Booked Slot: $_slotLabel',
      '• Material / Parts: $matText',
      if (_urgentFee > 0)
        '• Urgent Dispatch Fee: ₹${_urgentFee.toInt()}',
      '• Location: ${widget.fullAddress}',
      '• Note: Spare parts or additional material billed separately on-site or provided by user',
    ].join('\n');

    final banned = TaskValidation.checkBannedContent(_title, desc);
    if (banned != null) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(banned), backgroundColor: AppColors.danger));
      return;
    }

    final auth = context.read<AuthProvider>();
    if (!auth.isPosterMode) {
      final switched = await showProfileModeSwitchDialog(
        context,
        targetMode: 'poster',
        title: 'Switch to Poster Profile',
        message: 'Posting tasks requires a Poster profile.',
        actionLabel: 'Switch & Continue',
      );
      if (switched != true || !mounted) return;
    }
    if (!(auth.user?.isKycVerified ?? false)) {
      context.push('/kyc');
      return;
    }

    setState(() => _submitting = true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(color: _kCobalt),
              SizedBox(width: 16),
              Expanded(
                  child: Text('Task is posting...',
                      style: TextStyle(fontWeight: FontWeight.w700))),
            ],
          ),
        ),
      ),
    );

    bool posted = false;
    try {
      posted = await context.read<TaskProvider>().postTask({
        'title': _title,
        'description': desc,
        'category': widget.category.id,
        'price': _budget,
        'budget': _budget,
        'service_charge': 0.0,
        'serviceCharge': 0.0,
        'vehicleType': widget.vehicleType,
        'brand': widget.brand,
        'slotLabel': _slotLabel,
        'materialOption': widget.materialOption,
        'garageServices': widget.selectedServices,
        'location': {
          'lat': widget.location.latitude,
          'lng': widget.location.longitude,
          'address': widget.fullAddress,
        },
      });
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
    if (!mounted) return;
    setState(() => _submitting = false);

    if (posted) {
      var navigated = false;
      await TaskPostedSuccessDialog.show(
        context: context,
        title: _title,
        category: widget.category.id,
        budget: _budget,
        taskId: context.read<TaskProvider>().lastCreatedTaskId,
        onViewTasks: () {
          navigated = true;
          if (mounted) context.go('/my-tasks');
        },
        onGoHome: () {
          navigated = true;
          if (mounted) context.go('/home');
        },
      );
      if (!navigated && mounted) context.go('/my-tasks');
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              context.read<TaskProvider>().error ?? 'Failed to post task'),
          backgroundColor: AppColors.danger));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kStoneBg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded, color: _kNavy),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Workmate4u',
                          style: TextStyle(fontSize: 12, color: _kSub)),
                      Text('Book Time Slot',
                          style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              color: _kNavy)),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: _slotType == null
                            ? const Color(0xFFCBD5E1)
                            : _kCobalt,
                        width: 1.5,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Select Arrival Slot *',
                            style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: _kNavy)),
                        const SizedBox(height: 10),
                        _slotOptionCard(
                          id: 'urgent',
                          icon: Icons.flash_on_rounded,
                          title: 'Urgent Dispatch',
                          subtitle: 'Partner arrives within 45 mins',
                          badge: '+₹99',
                          activeBg: const Color(0xFFFFFBEB),
                          activeBorder: const Color(0xFFF59E0B),
                          activeColor: const Color(0xFFB45309),
                          onTap: () => setState(() {
                            _slotType = 'urgent';
                            _slotExpanded = false;
                          }),
                        ),
                        const SizedBox(height: 8),
                        _slotOptionCard(
                          id: 'time_slot',
                          icon: Icons.calendar_month_rounded,
                          title: 'Schedule Time Slot',
                          subtitle: _slotType == 'time_slot'
                              ? '$_day • $_timeSlot'
                              : 'Choose Today or Tomorrow & time window',
                          badge: _slotExpanded ? 'Hide' : 'Pick Slot',
                          activeBg: const Color(0xFFEFF6FF),
                          activeBorder: _kCobalt,
                          activeColor: _kCobalt,
                          trailingChevron: true,
                          onTap: () => setState(() {
                            if (_slotType == 'time_slot') {
                              _slotExpanded = !_slotExpanded;
                            } else {
                              _slotType = 'time_slot';
                              _slotExpanded = true;
                            }
                          }),
                        ),
                        if (_slotType == 'time_slot' && _slotExpanded)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(top: 10),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(14),
                              border:
                                  Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Select Day',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: _kSub)),
                                const SizedBox(height: 6),
                                Row(
                                  children: ['Today', 'Tomorrow'].map((d) {
                                    final sel = _day == d;
                                    return Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: ChoiceChip(
                                        label: Text(d),
                                        selected: sel,
                                        selectedColor: _kCobalt,
                                        labelStyle: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: sel ? Colors.white : _kNavy),
                                        onSelected: (_) =>
                                            setState(() => _day = d),
                                      ),
                                    );
                                  }).toList(),
                                ),
                                const SizedBox(height: 10),
                                const Text('Select Time Window',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: _kSub)),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: _slots.map((s) {
                                    final sel = _timeSlot == s;
                                    return ChoiceChip(
                                      label: Text(s),
                                      selected: sel,
                                      selectedColor: _kCobalt,
                                      labelStyle: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: sel ? Colors.white : _kNavy),
                                      onSelected: (_) => setState(() {
                                        _slotType = 'time_slot';
                                        _timeSlot = s;
                                        _slotExpanded = false;
                                      }),
                                    );
                                  }).toList(),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFE5E5E5)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.two_wheeler_rounded,
                                size: 20, color: _kNavy),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text('$_vLabel • ${widget.brand}',
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: _kNavy)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            const Icon(Icons.schedule_rounded,
                                size: 16, color: _kSub),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                  'Slot: ${_slotType == null ? "Select arrival slot above" : _slotLabel}',
                                  style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: _kNavy)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.location_on_outlined,
                                size: 16, color: _kSub),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(widget.fullAddress,
                                  style: const TextStyle(
                                      fontSize: 13, color: _kSub)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.build_outlined,
                                size: 16, color: _kSub),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                widget.materialOption == 'poster_provides'
                                    ? 'Material: Provided by you'
                                    : 'Material: Partner brings (billed on-site)',
                                style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: _kNavy),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline_rounded,
                            size: 16, color: Color(0xFFB45309)),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Note: Spare parts or additional material will be billed separately on-site, or provided by you.',
                            softWrap: true,
                            style: TextStyle(
                                fontSize: 12,
                                height: 1.35,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF92400E)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFE5E5E5)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Flexible(
                              child: Text('Selected Services',
                                  style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w800,
                                      color: _kNavy)),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: const Color(0xFFDCFCE7),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.check_circle_rounded,
                                      size: 13, color: Color(0xFF15803D)),
                                  SizedBox(width: 4),
                                  Text('No hidden charges',
                                      style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF15803D))),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        for (final s in widget.selectedServices)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                    child: Text(s['name'].toString(),
                                        style: const TextStyle(
                                            fontSize: 13.5, color: _kNavy))),
                                const SizedBox(width: 8),
                                Text(
                                    '₹${(s['price'] as num).toStringAsFixed(0)}',
                                    style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: _kNavy)),
                              ],
                            ),
                          ),
                        const Divider(height: 22),
                        _row(
                            'Services Subtotal', '₹${_sub.toStringAsFixed(0)}'),
                        if (_urgentFee > 0) ...[
                          const SizedBox(height: 6),
                          _row('Urgent Dispatch Fee',
                              '₹${_urgentFee.toStringAsFixed(0)}'),
                        ],
                        const SizedBox(height: 6),
                        _row('Platform Fee',
                            '₹${Task.posterPlatformFeeFlat.toStringAsFixed(0)}'),
                        const Divider(height: 24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Total Payable',
                                style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: _kNavy)),
                            Text('₹${_total.toStringAsFixed(0)}',
                                style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                    color: _kNavy)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            _BottomCta(
              label: _submitting
                  ? 'Posting...'
                  : 'Continue • ₹${_total.toStringAsFixed(0)}',
              onPressed: _submitting ? null : _confirmAndPost,
            ),
          ],
        ),
      ),
    );
  }

  Widget _slotOptionCard({
    required String id,
    required IconData icon,
    required String title,
    required String subtitle,
    required String badge,
    required Color activeBg,
    required Color activeBorder,
    required Color activeColor,
    required VoidCallback onTap,
    bool trailingChevron = false,
  }) {
    final sel = _slotType == id;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: sel ? activeBg : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: sel ? activeBorder : const Color(0xFFE2E8F0),
              width: sel ? 1.8 : 1.1),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: sel ? Colors.white : const Color(0xFFE2E8F0),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 19, color: sel ? activeColor : _kSub),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: sel ? activeColor : _kNavy)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      maxLines: 2,
                      softWrap: true,
                      style: const TextStyle(fontSize: 11.5, color: _kSub)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: sel ? Colors.white : const Color(0xFFE2E8F0),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(badge,
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: sel ? activeColor : _kNavy)),
            ),
            if (trailingChevron) ...[
              const SizedBox(width: 4),
              Icon(
                _slotExpanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 20,
                color: sel ? activeColor : _kSub,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _row(String l, String v) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(l, style: const TextStyle(fontSize: 13.5, color: _kSub)),
          Text(v,
              style: const TextStyle(
                  fontSize: 13.5, fontWeight: FontWeight.w600, color: _kNavy)),
        ],
      );
}

/// Brand logo badge backed by generated PNG assets with vector fallback.
class _BrandLogoBadge extends StatelessWidget {
  final String brand;
  final bool selected;
  const _BrandLogoBadge({required this.brand, required this.selected});

  String _assetPath() {
    final b = brand.toLowerCase();
    if (b.contains('honda')) return 'assets/images/brands/brand_honda.png';
    if (b.contains('hero')) return 'assets/images/brands/brand_hero.png';
    if (b.contains('chetak')) return 'assets/images/brands/brand_bajaj.png';
    if (b.contains('bajaj')) return 'assets/images/brands/brand_bajaj.png';
    if (b.contains('tvs')) return 'assets/images/brands/brand_tvs.png';
    if (b.contains('royal')) return 'assets/images/brands/brand_royal_enfield.png';
    if (b.contains('yamaha')) return 'assets/images/brands/brand_yamaha.png';
    if (b.contains('maruti')) return 'assets/images/brands/brand_maruti.png';
    if (b.contains('suzuki')) return 'assets/images/brands/brand_suzuki.png';
    if (b.contains('ktm')) return 'assets/images/brands/brand_ktm.png';
    if (b.contains('kawasaki')) return 'assets/images/brands/brand_kawasaki.png';
    if (b.contains('jawa')) return 'assets/images/brands/brand_jawa.png';
    if (b.contains('ola')) return 'assets/images/brands/brand_ola.png';
    if (b.contains('ather')) return 'assets/images/brands/brand_ather.png';
    if (b.contains('vespa')) return 'assets/images/brands/brand_vespa.png';
    if (b.contains('hyundai')) return 'assets/images/brands/brand_hyundai.png';
    if (b.contains('tata')) return 'assets/images/brands/brand_tata.png';
    if (b.contains('mahindra')) return 'assets/images/brands/brand_mahindra.png';
    if (b.contains('kia')) return 'assets/images/brands/brand_kia.png';
    if (b.contains('toyota')) return 'assets/images/brands/brand_toyota.png';
    if (b.contains('volkswagen')) return 'assets/images/brands/brand_vw.png';
    if (b.contains('skoda')) return 'assets/images/brands/brand_skoda.png';
    if (b.contains('mg')) return 'assets/images/brands/brand_mg.png';
    if (b.contains('renault')) return 'assets/images/brands/brand_renault.png';
    return 'assets/images/brands/brand_other.png';
  }

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      _assetPath(),
      width: 34,
      height: 34,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => SizedBox(
        width: 34,
        height: 34,
        child: CustomPaint(painter: _BrandLogoPainter(brand, selected)),
      ),
    );
  }
}

String _serviceAsset(String name) {
  final n = name.toLowerCase();
  if (n.contains('oil')) return 'assets/images/services/svc_oil_change.png';
  if (n.contains('wash') || n.contains('general')) {
    return 'assets/images/services/svc_general_service.png';
  }
  if (n.contains('chain')) return 'assets/images/services/svc_chain_clean.png';
  if (n.contains('brake')) return 'assets/images/services/svc_brake_pad.png';
  if (n.contains('battery')) return 'assets/images/services/svc_battery.png';
  if (n.contains('clutch')) return 'assets/images/services/svc_clutch_cable.png';
  if (n.contains('ac ')) return 'assets/images/services/svc_ac_service.png';
  return 'assets/images/services/svc_tyre_puncture.png';
}

class _BrandLogoPainter extends CustomPainter {
  final String brand;
  final bool selected;
  _BrandLogoPainter(this.brand, this.selected);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final b = brand.toLowerCase();
    final Color c = b.contains('honda') || b.contains('hero') || b.contains('mahindra')
        ? const Color(0xFFDC2626)
        : b.contains('ktm')
            ? const Color(0xFFEA580C)
            : b.contains('kawasaki')
                ? const Color(0xFF16A34A)
                : b.contains('royal')
                    ? const Color(0xFFB45309)
                    : b.contains('ola') || b.contains('ather')
                        ? const Color(0xFF0D9488)
                        : const Color(0xFF1D4ED8);

    canvas.drawCircle(
      Offset(w / 2, h / 2),
      w * 0.46,
      Paint()..color = c.withValues(alpha: selected ? 0.14 : 0.08),
    );
    canvas.drawCircle(
      Offset(w / 2, h / 2),
      w * 0.46,
      Paint()
        ..color = c.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    final p = Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = c;

    if (b.contains('honda')) {
      final wing = Path()
        ..moveTo(w * 0.24, h * 0.62)
        ..lineTo(w * 0.72, h * 0.34)
        ..lineTo(w * 0.62, h * 0.5)
        ..lineTo(w * 0.76, h * 0.52)
        ..lineTo(w * 0.36, h * 0.68)
        ..close();
      canvas.drawPath(wing, fill);
    } else if (b.contains('yamaha')) {
      canvas.drawCircle(Offset(w / 2, h / 2), w * 0.28, p);
      for (var i = 0; i < 3; i++) {
        final a = -math.pi / 2 + i * (2 * math.pi / 3);
        canvas.drawLine(Offset(w / 2, h / 2),
            Offset(w / 2 + math.cos(a) * w * 0.26, h / 2 + math.sin(a) * w * 0.26), p);
      }
    } else if (b.contains('suzuki') || b.contains('maruti')) {
      final s = Path()
        ..moveTo(w * 0.64, h * 0.28)
        ..lineTo(w * 0.34, h * 0.44)
        ..lineTo(w * 0.66, h * 0.56)
        ..lineTo(w * 0.36, h * 0.72);
      canvas.drawPath(s, p..strokeWidth = 2.4);
    } else if (b.contains('royal')) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(w * 0.24, h * 0.32, w * 0.52, h * 0.36),
              const Radius.circular(6)),
          p);
      _drawText(canvas, size, 'RE', c, 10);
    } else if (b.contains('ktm')) {
      _drawText(canvas, size, 'KTM', c, 9.5);
    } else if (b.contains('tvs')) {
      _drawText(canvas, size, 'TVS', c, 9.5);
    } else if (b.contains('jawa')) {
      canvas.drawOval(Rect.fromLTWH(w * 0.18, h * 0.34, w * 0.64, h * 0.32), p);
      _drawText(canvas, size, 'J', c, 10);
    } else {
      final abbr = brand == 'Other' ? '?' : brand.substring(0, 1).toUpperCase();
      _drawText(canvas, size, abbr, c, 13);
    }
  }

  void _drawText(Canvas canvas, Size s, String t, Color c, double fs) {
    final tp = TextPainter(
      text: TextSpan(
          text: t,
          style: TextStyle(
              color: c, fontSize: fs, fontWeight: FontWeight.w900)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((s.width - tp.width) / 2, (s.height - tp.height) / 2));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// High-detail 3/4-angle 3D metallic blue SUV illustration for Car card.
class _Car3DPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.drawOval(
      Rect.fromLTWH(w * 0.06, h * 0.78, w * 0.88, h * 0.15),
      Paint()..color = const Color(0x280F172A),
    );
    // Roof + cabin
    final cabin = Path()
      ..moveTo(w * 0.22, h * 0.42)
      ..lineTo(w * 0.36, h * 0.18)
      ..lineTo(w * 0.76, h * 0.2)
      ..lineTo(w * 0.88, h * 0.42)
      ..close();
    canvas.drawPath(
      cabin,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF93C5FD), Color(0xFF2563EB)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );
    // Body shell
    final body = Path()
      ..moveTo(w * 0.08, h * 0.56)
      ..quadraticBezierTo(w * 0.1, h * 0.42, w * 0.24, h * 0.4)
      ..lineTo(w * 0.88, h * 0.42)
      ..quadraticBezierTo(w * 0.94, h * 0.5, w * 0.92, h * 0.68)
      ..lineTo(w * 0.1, h * 0.7)
      ..quadraticBezierTo(w * 0.06, h * 0.66, w * 0.08, h * 0.56)
      ..close();
    canvas.drawPath(
      body,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF3B82F6), Color(0xFF1E40AF)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );
    // Windshield & side glass
    final glass = Path()
      ..moveTo(w * 0.26, h * 0.4)
      ..lineTo(w * 0.38, h * 0.22)
      ..lineTo(w * 0.56, h * 0.22)
      ..lineTo(w * 0.5, h * 0.4)
      ..close();
    canvas.drawPath(glass, Paint()..color = const Color(0xFFE0F2FE));
    final sideGlass = Path()
      ..moveTo(w * 0.54, h * 0.4)
      ..lineTo(w * 0.6, h * 0.23)
      ..lineTo(w * 0.74, h * 0.24)
      ..lineTo(w * 0.84, h * 0.4)
      ..close();
    canvas.drawPath(sideGlass, Paint()..color = const Color(0xFFBAE6FD));
    // Headlight & grille
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.11, h * 0.5, w * 0.12, h * 0.08),
          const Radius.circular(3)),
      Paint()..color = const Color(0xFFFEF9C3),
    );
    // Alloy wheels
    for (final cx in [w * 0.28, w * 0.74]) {
      canvas.drawCircle(Offset(cx, h * 0.71), h * 0.15,
          Paint()..color = const Color(0xFF0F172A));
      canvas.drawCircle(Offset(cx, h * 0.71), h * 0.08,
          Paint()..color = const Color(0xFFE2E8F0));
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Detailed duotone illustrated service graphics.
class _ServiceIllustrationPainter extends CustomPainter {
  final String name;
  _ServiceIllustrationPainter(this.name);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final n = name.toLowerCase();
    final stroke = Paint()
      ..color = const Color(0xFF1E293B)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fillBlue = Paint()..color = const Color(0xFFDBEAFE);
    final fillCobalt = Paint()..color = const Color(0xFF3B82F6);

    if (n.contains('oil')) {
      final bottle = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.22, h * 0.26, w * 0.54, h * 0.62),
          const Radius.circular(6));
      canvas.drawRRect(bottle, fillBlue);
      canvas.drawRRect(bottle, stroke);
      canvas.drawRect(
          Rect.fromLTWH(w * 0.36, h * 0.12, w * 0.26, h * 0.14), fillCobalt);
      canvas.drawOval(
          Rect.fromLTWH(w * 0.39, h * 0.46, w * 0.2, h * 0.24), fillCobalt);
    } else if (n.contains('wash') || n.contains('general')) {
      for (final pt in [Offset(w * 0.24, h * 0.24), Offset(w * 0.76, h * 0.32), Offset(w * 0.72, h * 0.68)]) {
        canvas.drawCircle(pt, 3.8, fillCobalt);
      }
      canvas.drawLine(
          Offset(w * 0.24, h * 0.78),
          Offset(w * 0.76, h * 0.26),
          Paint()
            ..color = const Color(0xFF60A5FA)
            ..strokeWidth = 8
            ..strokeCap = StrokeCap.round);
      canvas.drawLine(Offset(w * 0.24, h * 0.78), Offset(w * 0.76, h * 0.26), stroke);
      canvas.drawCircle(Offset(w * 0.76, h * 0.26), 7, fillBlue);
      canvas.drawCircle(Offset(w * 0.76, h * 0.26), 7, stroke);
    } else if (n.contains('brake')) {
      canvas.drawCircle(Offset(w * 0.5, h * 0.54), w * 0.34, fillBlue);
      canvas.drawCircle(Offset(w * 0.5, h * 0.54), w * 0.34, stroke);
      canvas.drawCircle(Offset(w * 0.5, h * 0.54), w * 0.12, Paint()..color = Colors.white);
      canvas.drawCircle(Offset(w * 0.5, h * 0.54), w * 0.12, stroke);
      final cal = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.48, h * 0.14, w * 0.36, h * 0.25),
          const Radius.circular(5));
      canvas.drawRRect(cal, fillCobalt);
      canvas.drawRRect(cal, stroke);
    } else if (n.contains('chain')) {
      canvas.drawCircle(Offset(w * 0.36, h * 0.58), w * 0.24, fillBlue);
      canvas.drawCircle(Offset(w * 0.36, h * 0.58), w * 0.24, stroke);
      for (var i = 0; i < 6; i++) {
        final a = i * math.pi / 3;
        canvas.drawCircle(
            Offset(w * 0.36 + math.cos(a) * w * 0.24,
                h * 0.58 + math.sin(a) * w * 0.24),
            2.4,
            fillCobalt);
      }
      final spray = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.62, h * 0.18, w * 0.24, h * 0.44),
          const Radius.circular(4));
      canvas.drawRRect(spray, fillCobalt);
      canvas.drawRRect(spray, stroke);
    } else if (n.contains('battery')) {
      final box = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.16, h * 0.3, w * 0.68, h * 0.52),
          const Radius.circular(6));
      canvas.drawRRect(box, fillBlue);
      canvas.drawRRect(box, stroke);
      canvas.drawRect(
          Rect.fromLTWH(w * 0.26, h * 0.2, w * 0.14, h * 0.1), fillCobalt);
      canvas.drawRect(
          Rect.fromLTWH(w * 0.6, h * 0.2, w * 0.14, h * 0.1), fillCobalt);
      final bolt = Path()
        ..moveTo(w * 0.54, h * 0.38)
        ..lineTo(w * 0.42, h * 0.56)
        ..lineTo(w * 0.52, h * 0.56)
        ..lineTo(w * 0.46, h * 0.74)
        ..lineTo(w * 0.6, h * 0.52)
        ..lineTo(w * 0.5, h * 0.52)
        ..close();
      canvas.drawPath(bolt, fillCobalt);
    } else {
      canvas.drawCircle(Offset(w * 0.5, h * 0.52), w * 0.35, fillCobalt);
      canvas.drawCircle(Offset(w * 0.5, h * 0.52), w * 0.35, stroke);
      canvas.drawCircle(Offset(w * 0.5, h * 0.52), w * 0.18, Paint()..color = Colors.white);
      canvas.drawCircle(Offset(w * 0.5, h * 0.52), w * 0.18, stroke);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

String _cap(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

InputDecoration _searchDeco(String hint) => InputDecoration(
      hintText: hint,
      prefixIcon: const Icon(Icons.search_rounded),
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
    );

InputDecoration _inputDeco(String label, {String? hint}) => InputDecoration(
      labelText: label,
      hintText: hint,
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    );

class _BottomCta extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const _BottomCta({required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.fromLTRB(
            16, 12, 16, MediaQuery.of(context).padding.bottom + 12),
        color: Colors.white,
        child: SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: _kCobalt,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(label,
                style: const TextStyle(
                    fontSize: 15.5, fontWeight: FontWeight.w800)),
          ),
        ),
      );
}
