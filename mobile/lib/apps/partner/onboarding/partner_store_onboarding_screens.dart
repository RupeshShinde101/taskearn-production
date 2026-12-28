import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/services/partner_api_service.dart';
import '../../../providers/auth_provider.dart';
import '../../../services/storage_service.dart';
import '../../../theme/stitch_theme.dart';
import '../store_subscription_dialog.dart';
import 'partner_onboarding_helpers.dart';

/// Store Step 2: Store Setup (Stitch Refined Cobalt design).
class PartnerStoreDetailsScreen extends StatefulWidget {
  final String storeCategory;

  const PartnerStoreDetailsScreen({
    super.key,
    required this.storeCategory,
  });

  @override
  State<PartnerStoreDetailsScreen> createState() =>
      _PartnerStoreDetailsScreenState();
}

class _PartnerStoreDetailsScreenState extends State<PartnerStoreDetailsScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _ownerNameCtrl;
  late final TextEditingController _phoneCtrl;
  final _storeNameCtrl = TextEditingController();
  final _gstNumberCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _pincodeCtrl = TextEditingController();

  bool _gstEnabled = false;
  double _gstRate = 5.0;
  double _lat = 18.5204;
  double _lng = 73.8567;
  bool _gpsPinned = false;
  String _pinnedAreaLabel = '';
  bool _locating = false;
  CapturedImageResult? _storeOwnerPhoto;
  final Set<String> _garageVehicleTypes = {'bike', 'scooty', 'car'};

  @override
  void initState() {
    super.initState();
    final user = context.read<AuthProvider>().user;
    _ownerNameCtrl = TextEditingController(text: user?.name ?? '');
    _phoneCtrl = TextEditingController(text: user?.phone ?? '');
    _addressCtrl.text = user?.partnerAddress ??
        StorageService.getString('partner_setup_address') ??
        '';
    _pincodeCtrl.text = user?.partnerPincode ??
        StorageService.getString('partner_setup_pincode') ??
        '';
    final savedLat =
        double.tryParse(StorageService.getString('partner_setup_lat') ?? '');
    final savedLng =
        double.tryParse(StorageService.getString('partner_setup_lng') ?? '');
    if (savedLat != null && savedLng != null) {
      _lat = savedLat;
      _lng = savedLng;
      _gpsPinned = true;
    } else {
      _fetchGps(userInitiated: false);
    }
  }

  @override
  void dispose() {
    _ownerNameCtrl.dispose();
    _phoneCtrl.dispose();
    _storeNameCtrl.dispose();
    _gstNumberCtrl.dispose();
    _addressCtrl.dispose();
    _pincodeCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchGps({bool userInitiated = true}) async {
    setState(() => _locating = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.whileInUse ||
          perm == LocationPermission.always) {
        final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
        );
        String resolvedPin = '';
        String resolvedArea = '';
        try {
          final places = await placemarkFromCoordinates(
            pos.latitude,
            pos.longitude,
          ).timeout(const Duration(seconds: 6));
          if (places.isNotEmpty) {
            final p = places.first;
            final rawPin = (p.postalCode ?? '').replaceAll(RegExp(r'\D'), '');
            if (rawPin.length == 6) resolvedPin = rawPin;
            resolvedArea = [p.subLocality, p.locality]
                .where((s) => s != null && s.trim().isNotEmpty)
                .join(', ');
          }
        } catch (_) {}

        await StorageService.setString(
            'partner_setup_lat', pos.latitude.toString());
        await StorageService.setString(
            'partner_setup_lng', pos.longitude.toString());
        if (resolvedPin.isNotEmpty) {
          await StorageService.setString('partner_setup_pincode', resolvedPin);
        }

        if (mounted) {
          setState(() {
            _lat = pos.latitude;
            _lng = pos.longitude;
            _gpsPinned = true;
            _pinnedAreaLabel = resolvedArea;
            if (resolvedPin.isNotEmpty) {
              _pincodeCtrl.text = resolvedPin;
            }
          });
          if (userInitiated) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  resolvedPin.isNotEmpty
                      ? 'Store location pinned permanently • Pincode $resolvedPin filled.'
                      : 'Store location pinned permanently.',
                ),
                backgroundColor: StitchColors.primary,
              ),
            );
          }
        }
      } else if (userInitiated && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Location permission is required to pin your store location.'),
            backgroundColor: StitchColors.error,
          ),
        );
      }
    } catch (_) {
      if (userInitiated && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Could not fetch GPS location. Please enable GPS and try again.'),
            backgroundColor: StitchColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _captureStoreOwnerPhoto() async {
    final res = await captureLivePhoto(context, frontCamera: false);
    if (res != null && mounted) {
      setState(() => _storeOwnerPhoto = res);
    }
  }

  Future<void> _onContinue() async {
    if (!_formKey.currentState!.validate()) return;
    if (widget.storeCategory == 'garage' && _garageVehicleTypes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Please select at least one vehicle type (Bike, Scooty, or Car).'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }
    if (_storeOwnerPhoto == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Please take a live business proof photo of your Store and Owner together.'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }

    await PartnerApiService.saveLocalPartnerState(
      category: 'store',
      subcategory: widget.storeCategory,
      step: 'store_catalog',
      address: _addressCtrl.text.trim(),
      pincode: _pincodeCtrl.text.trim(),
    );

    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PartnerStoreCatalogScreen(
          storeCategory: widget.storeCategory,
          ownerName: _ownerNameCtrl.text.trim(),
          ownerPhone: _phoneCtrl.text.trim(),
          storeName: _storeNameCtrl.text.trim(),
          gstEnabled: _gstEnabled,
          gstNumber:
              _gstEnabled ? _gstNumberCtrl.text.trim().toUpperCase() : null,
          gstRate: _gstEnabled ? _gstRate : 0.0,
          address: _addressCtrl.text.trim(),
          pincode: _pincodeCtrl.text.trim(),
          lat: _lat,
          lng: _lng,
          storeOwnerPhotoDataUri: _storeOwnerPhoto!.dataUri,
          garageVehicleTypes: widget.storeCategory == 'garage'
              ? _garageVehicleTypes.toList()
              : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final catTitle = formatPartnerSubcategoryLabel(widget.storeCategory);
    final isGarage = widget.storeCategory == 'garage';
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return Theme(
      data: partnerStitchThemeOverlay(context),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        },
        child: Scaffold(
          backgroundColor: StitchColors.canvas,
          body: StitchMapCanvasBackground(
            child: Form(
              key: _formKey,
              child: Column(
                children: [
                  PartnerStitchHeader(
                    title: '$catTitle Setup',
                    showLogo: true,
                    onBack: () {
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).pop();
                      }
                    },
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad + 32),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Store Category Flow Banner
                          StitchFadeSlideIn(
                            child: PartnerStitchCard(
                              padding: const EdgeInsets.all(12),
                              borderColor:
                                  StitchColors.primary.withValues(alpha: 0.5),
                              child: Row(
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: StitchColors.surfaceLow,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: StitchColors.outlineVariant,
                                      ),
                                    ),
                                    child: Icon(
                                      isGarage
                                          ? Icons.car_repair_outlined
                                          : Icons.storefront_outlined,
                                      size: 20,
                                      color: StitchColors.primary,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      '$catTitle • Next: User KYC → Catalog',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: StitchColors.primary,
                                        letterSpacing: 0.2,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),

                          // Store Details Form Card
                          StitchFadeSlideIn(
                            delay: const Duration(milliseconds: 50),
                            child: PartnerStitchCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  PartnerStitchLabeledField(
                                    label: 'Business Owner Name *',
                                    field: TextFormField(
                                      controller: _ownerNameCtrl,
                                      decoration: const InputDecoration(
                                        hintText: 'Enter business owner name',
                                        prefixIcon: Icon(
                                          Icons.person_outline_rounded,
                                          size: 20,
                                        ),
                                      ),
                                      validator: (v) =>
                                          (v == null || v.trim().length < 2)
                                              ? 'Enter business owner name'
                                              : null,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  PartnerStitchLabeledField(
                                    label: 'Mobile Number *',
                                    field: TextFormField(
                                      controller: _phoneCtrl,
                                      keyboardType: TextInputType.phone,
                                      inputFormatters: [
                                        FilteringTextInputFormatter.digitsOnly,
                                        LengthLimitingTextInputFormatter(10),
                                      ],
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
                                        fontFeatures: [
                                          FontFeature.tabularFigures()
                                        ],
                                      ),
                                      decoration: const InputDecoration(
                                        hintText:
                                            'Enter 10-digit mobile number',
                                        prefixIcon: Icon(
                                          Icons.call_outlined,
                                          size: 20,
                                        ),
                                      ),
                                      validator: (v) {
                                        final digits = (v ?? '')
                                            .replaceAll(RegExp(r'\D'), '');
                                        return digits.length < 10
                                            ? 'Enter valid 10-digit mobile number'
                                            : null;
                                      },
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  PartnerStitchLabeledField(
                                    label: isGarage
                                        ? 'Garage / Workshop Name *'
                                        : 'Store / Business Name *',
                                    field: TextFormField(
                                      controller: _storeNameCtrl,
                                      decoration: InputDecoration(
                                        hintText: isGarage
                                            ? 'Enter your garage name'
                                            : 'Enter your store name',
                                        prefixIcon: Icon(
                                          isGarage
                                              ? Icons.car_repair_outlined
                                              : Icons.store_outlined,
                                          size: 20,
                                        ),
                                      ),
                                      validator: (v) =>
                                          (v == null || v.trim().length < 2)
                                              ? (isGarage
                                                  ? 'Enter garage name'
                                                  : 'Enter store name')
                                              : null,
                                    ),
                                  ),
                                  if (isGarage) ...[
                                    const SizedBox(height: 16),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: StitchColors.surfaceLow,
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: StitchColors.outlineVariant,
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            'Vehicle Types Serviced *',
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                              color: StitchColors.primary,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          const Text(
                                            'Select the vehicles your garage services (Bike, Scooty, Car, or All).',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color:
                                                  StitchColors.onSurfaceVariant,
                                            ),
                                          ),
                                          const SizedBox(height: 10),
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 8,
                                            children: [
                                              for (final opt in const [
                                                (
                                                  'bike',
                                                  'Bike',
                                                  Icons.two_wheeler_rounded
                                                ),
                                                (
                                                  'scooty',
                                                  'Scooty',
                                                  Icons.moped_rounded
                                                ),
                                                (
                                                  'car',
                                                  'Car',
                                                  Icons.directions_car_rounded
                                                ),
                                              ])
                                                FilterChip(
                                                  selected: _garageVehicleTypes
                                                      .contains(opt.$1),
                                                  avatar: Icon(
                                                    opt.$3,
                                                    size: 16,
                                                    color: _garageVehicleTypes
                                                            .contains(opt.$1)
                                                        ? Colors.white
                                                        : StitchColors.primary,
                                                  ),
                                                  label: Text(
                                                    opt.$2,
                                                    style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: _garageVehicleTypes
                                                              .contains(opt.$1)
                                                          ? Colors.white
                                                          : StitchColors
                                                              .onSurface,
                                                    ),
                                                  ),
                                                  selectedColor:
                                                      StitchColors.primary,
                                                  backgroundColor: StitchColors
                                                      .surfaceLowest,
                                                  checkmarkColor: Colors.white,
                                                  side: BorderSide(
                                                    color: _garageVehicleTypes
                                                            .contains(opt.$1)
                                                        ? StitchColors.primary
                                                        : StitchColors
                                                            .outlineVariant,
                                                  ),
                                                  onSelected: (sel) {
                                                    setState(() {
                                                      if (sel) {
                                                        _garageVehicleTypes
                                                            .add(opt.$1);
                                                      } else {
                                                        _garageVehicleTypes
                                                            .remove(opt.$1);
                                                      }
                                                    });
                                                  },
                                                ),
                                              ActionChip(
                                                avatar: Icon(
                                                  Icons.done_all_rounded,
                                                  size: 16,
                                                  color:
                                                      _garageVehicleTypes
                                                                  .length ==
                                                              3
                                                          ? Colors.white
                                                          : StitchColors
                                                              .primary,
                                                ),
                                                label: Text(
                                                  'All of the Above',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    color: _garageVehicleTypes
                                                                .length ==
                                                            3
                                                        ? Colors.white
                                                        : StitchColors.primary,
                                                  ),
                                                ),
                                                backgroundColor:
                                                    _garageVehicleTypes
                                                                .length ==
                                                            3
                                                        ? StitchColors.primary
                                                        : StitchColors
                                                            .surfaceLowest,
                                                side: const BorderSide(
                                                  color: StitchColors.primary,
                                                ),
                                                onPressed: () {
                                                  setState(() {
                                                    if (_garageVehicleTypes
                                                            .length ==
                                                        3) {
                                                      _garageVehicleTypes
                                                          .clear();
                                                    } else {
                                                      _garageVehicleTypes
                                                        ..clear()
                                                        ..addAll([
                                                          'bike',
                                                          'scooty',
                                                          'car'
                                                        ]);
                                                    }
                                                  });
                                                },
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 16),

                                  // GST Registered Business Toggle Box
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: StitchColors.surfaceLow,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: _gstEnabled
                                            ? StitchColors.primary
                                            : StitchColors.outlineVariant,
                                        width: _gstEnabled ? 1.4 : 1,
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  const Text(
                                                    'GST Registered Business',
                                                    style: TextStyle(
                                                      fontSize: 14,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color:
                                                          StitchColors.primary,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    _gstEnabled
                                                        ? 'On — GSTIN required below'
                                                        : 'Off — skip GST number',
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: StitchColors
                                                          .onSurfaceVariant,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            PartnerStitchSwitch(
                                              value: _gstEnabled,
                                              onChanged: (v) => setState(
                                                  () => _gstEnabled = v),
                                            ),
                                          ],
                                        ),
                                        if (_gstEnabled) ...[
                                          const SizedBox(height: 12),
                                          TextFormField(
                                            controller: _gstNumberCtrl,
                                            textCapitalization:
                                                TextCapitalization.characters,
                                            maxLength: 15,
                                            decoration: const InputDecoration(
                                              fillColor:
                                                  StitchColors.surfaceLowest,
                                              counterText: '',
                                              hintText:
                                                  '15-Digit GSTIN (e.g. 27AABCU9603R1ZM)',
                                            ),
                                            validator: (v) {
                                              if (!_gstEnabled) return null;
                                              if (v == null ||
                                                  v.trim().length != 15) {
                                                return 'Enter valid 15-character GSTIN';
                                              }
                                              return null;
                                            },
                                          ),
                                          const SizedBox(height: 10),
                                          DropdownButtonFormField<double>(
                                            initialValue: _gstRate,
                                            decoration: const InputDecoration(
                                              fillColor:
                                                  StitchColors.surfaceLowest,
                                              hintText:
                                                  'Applicable GST Slab (%)',
                                            ),
                                            items: const [
                                              DropdownMenuItem(
                                                value: 5.0,
                                                child: Text('5% GST'),
                                              ),
                                              DropdownMenuItem(
                                                value: 12.0,
                                                child: Text('12% GST'),
                                              ),
                                              DropdownMenuItem(
                                                value: 18.0,
                                                child: Text('18% GST'),
                                              ),
                                            ],
                                            onChanged: (v) => setState(
                                                () => _gstRate = v ?? 5.0),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 16),

                                  // Full Shop Address
                                  PartnerStitchLabeledField(
                                    label:
                                        'Full Shop Address (Shop No, Street, Landmark) *',
                                    field: TextFormField(
                                      controller: _addressCtrl,
                                      maxLines: 2,
                                      decoration: const InputDecoration(
                                        hintText:
                                            'Shop No., Building, Street, Landmark',
                                        prefixIcon: Icon(
                                          Icons.location_on_outlined,
                                          size: 20,
                                        ),
                                      ),
                                      validator: (v) =>
                                          (v == null || v.trim().length < 8)
                                              ? 'Enter complete shop address'
                                              : null,
                                    ),
                                  ),
                                  const SizedBox(height: 16),

                                  // Pincode + Pinned Location
                                  PartnerStitchLabeledField(
                                    label: 'Pincode *',
                                    trailing: ValueListenableBuilder<
                                        TextEditingValue>(
                                      valueListenable: _pincodeCtrl,
                                      builder: (_, val, __) => Text(
                                        '${val.text.length}/6',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: StitchColors.onSurfaceVariant,
                                          fontFeatures: [
                                            FontFeature.tabularFigures()
                                          ],
                                        ),
                                      ),
                                    ),
                                    field: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: TextFormField(
                                            controller: _pincodeCtrl,
                                            keyboardType: TextInputType.number,
                                            inputFormatters: [
                                              FilteringTextInputFormatter
                                                  .digitsOnly,
                                              LengthLimitingTextInputFormatter(
                                                  6),
                                            ],
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w500,
                                              fontFeatures: [
                                                FontFeature.tabularFigures()
                                              ],
                                            ),
                                            decoration: const InputDecoration(
                                              hintText: '6-digit pincode',
                                              prefixIcon: Icon(
                                                Icons.pin_drop_outlined,
                                                size: 20,
                                              ),
                                            ),
                                            validator: (v) => (v == null ||
                                                    v.trim().length != 6)
                                                ? '6-digit pincode'
                                                : null,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        StitchPressScale(
                                          pressedScale: 0.96,
                                          onTap: _locating
                                              ? null
                                              : () => _fetchGps(
                                                    userInitiated: true,
                                                  ),
                                          child: Container(
                                            height: 48,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                            ),
                                            decoration: BoxDecoration(
                                              color: StitchColors.surfaceLow,
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              border: Border.all(
                                                color: _gpsPinned
                                                    ? StitchColors.primary
                                                    : StitchColors
                                                        .outlineVariant,
                                                width: _gpsPinned ? 1.2 : 1,
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (_locating)
                                                  const SizedBox(
                                                    width: 16,
                                                    height: 16,
                                                    child:
                                                        CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      color:
                                                          StitchColors.primary,
                                                    ),
                                                  )
                                                else
                                                  Icon(
                                                    _gpsPinned
                                                        ? Icons
                                                            .check_circle_rounded
                                                        : Icons
                                                            .my_location_rounded,
                                                    size: 18,
                                                    color: StitchColors.primary,
                                                  ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  _gpsPinned
                                                      ? 'Pinned'
                                                      : 'Pin GPS',
                                                  style: const TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w600,
                                                    color: StitchColors.primary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  if (_gpsPinned)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: StitchColors.accentMint,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                          color: StitchColors.accentMintInk
                                              .withValues(alpha: 0.2),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.verified_rounded,
                                            size: 14,
                                            color: StitchColors.accentMintInk,
                                          ),
                                          const SizedBox(width: 6),
                                          Flexible(
                                            child: Text(
                                              _pinnedAreaLabel.isNotEmpty
                                                  ? 'Store location pinned permanently ($_pinnedAreaLabel)'
                                                  : 'Store location pinned permanently',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color:
                                                    StitchColors.accentMintInk,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  else
                                    const Text(
                                      'Tap Pin GPS to save store location & auto-fill pincode',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: StitchColors.onSurfaceVariant,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),

                          // Business Proof Photo Card
                          StitchFadeSlideIn(
                            delay: const Duration(milliseconds: 100),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Business Proof: Live Photo of Store & Owner Together *',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: StitchColors.primary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                _storeOwnerPhoto != null
                                    ? StitchPressScale(
                                        pressedScale: 0.99,
                                        onTap: _captureStoreOwnerPhoto,
                                        child: PartnerStitchCard(
                                          padding: const EdgeInsets.all(14),
                                          borderColor: StitchColors.primary,
                                          borderWidth: 1.6,
                                          child: Row(
                                            children: [
                                              ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(14),
                                                child: Image.file(
                                                  File(_storeOwnerPhoto!.path),
                                                  width: 72,
                                                  height: 72,
                                                  fit: BoxFit.cover,
                                                ),
                                              ),
                                              const SizedBox(width: 14),
                                              const Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      'Store + Owner Photo Captured',
                                                      style: TextStyle(
                                                        fontSize: 14.5,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: StitchColors
                                                            .primary,
                                                      ),
                                                    ),
                                                    SizedBox(height: 3),
                                                    Text(
                                                      'Tap to retake photo',
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        color: StitchColors
                                                            .onSurfaceVariant,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              Container(
                                                width: 36,
                                                height: 36,
                                                decoration: const BoxDecoration(
                                                  color:
                                                      StitchColors.surfaceLow,
                                                  shape: BoxShape.circle,
                                                ),
                                                child: const Icon(
                                                  Icons.camera_alt_outlined,
                                                  color: StitchColors.primary,
                                                  size: 18,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      )
                                    : PartnerStitchDashedBox(
                                        onTap: _captureStoreOwnerPhoto,
                                        child: Column(
                                          children: [
                                            Container(
                                              width: 48,
                                              height: 48,
                                              decoration: BoxDecoration(
                                                color: StitchColors.surfaceLow,
                                                shape: BoxShape.circle,
                                                border: Border.all(
                                                  color: StitchColors
                                                      .outlineVariant,
                                                ),
                                              ),
                                              child: const Icon(
                                                Icons.add_a_photo_outlined,
                                                color: StitchColors.primary,
                                                size: 24,
                                              ),
                                            ),
                                            const SizedBox(height: 8),
                                            const Text(
                                              'Capture Live Store + Owner Photo',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                                color: StitchColors.primary,
                                              ),
                                            ),
                                            const SizedBox(height: 3),
                                            const Text(
                                              'Stand in front of your store & click live photo',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: StitchColors
                                                    .onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),

                          // Primary CTA
                          StitchFadeSlideIn(
                            delay: const Duration(milliseconds: 140),
                            child: PartnerStitchPrimaryButton(
                              label: isGarage
                                  ? 'Continue to Services'
                                  : 'Continue to Product Catalog',
                              trailingIcon: Icons.arrow_forward_rounded,
                              onPressed: _onContinue,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Store Step 4: Store Catalog Selection (Stitch Refined Cobalt design).
class PartnerStoreCatalogScreen extends StatefulWidget {
  final String storeCategory;
  final String ownerName;
  final String ownerPhone;
  final String storeName;
  final bool gstEnabled;
  final String? gstNumber;
  final double gstRate;
  final String address;
  final String pincode;
  final double lat;
  final double lng;
  final String storeOwnerPhotoDataUri;
  final List<String>? garageVehicleTypes;

  const PartnerStoreCatalogScreen({
    super.key,
    required this.storeCategory,
    required this.ownerName,
    this.ownerPhone = '',
    required this.storeName,
    required this.gstEnabled,
    this.gstNumber,
    required this.gstRate,
    required this.address,
    required this.pincode,
    required this.lat,
    required this.lng,
    required this.storeOwnerPhotoDataUri,
    this.garageVehicleTypes,
  });

  @override
  State<PartnerStoreCatalogScreen> createState() =>
      _PartnerStoreCatalogScreenState();
}

class _PartnerStoreCatalogScreenState extends State<PartnerStoreCatalogScreen> {
  bool _loading = true;
  bool _submitting = false;
  int? _submittedStoreId;
  List<Map<String, dynamic>> _items = [];
  String _searchQuery = '';
  String _selectedCat = 'All';
  final Map<int, bool> _selected = {};
  final Map<int, TextEditingController> _priceCtrls = {};

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  @override
  void dispose() {
    for (final c in _priceCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  int get _selectedCount => _selected.values.where((v) => v).length;

  Future<void> _loadCatalog() async {
    setState(() => _loading = true);
    try {
      var list = await PartnerApiService.getMasterProducts(
        category: widget.storeCategory,
      );
      if (widget.storeCategory == 'garage' &&
          widget.garageVehicleTypes != null &&
          widget.garageVehicleTypes!.isNotEmpty) {
        final allowed =
            widget.garageVehicleTypes!.map((e) => e.toLowerCase()).toSet();
        list = list.where((it) {
          final nm = (it['name'] ?? '').toString().toLowerCase();
          if (nm.startsWith('bike ') && !allowed.contains('bike')) return false;
          if (nm.startsWith('scooty ') && !allowed.contains('scooty')) {
            return false;
          }
          if (nm.startsWith('car ') && !allowed.contains('car')) return false;
          return true;
        }).toList();
      }
      if (!mounted) return;
      for (var i = 0; i < list.length; i++) {
        final def =
            double.tryParse(list[i]['default_price']?.toString() ?? '50') ?? 50;
        _selected[i] = widget.storeCategory == 'garage' ? true : i < 5;
        _priceCtrls[i] = TextEditingController(text: def.toStringAsFixed(0));
      }
      setState(() {
        _items = list;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addCustomItemDialog() async {
    final nameCtrl = TextEditingController();
    final unitCtrl = TextEditingController(text: '1 pc');
    final priceCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: partnerStitchThemeOverlay(ctx),
        child: Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 20),
          child: PartnerStitchModalPop(
            child: PartnerStitchCard(
              radius: 24,
              padding: const EdgeInsets.all(20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: StitchColors.surfaceLow,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: StitchColors.outlineVariant,
                            ),
                          ),
                          child: const Icon(
                            Icons.add_shopping_cart_rounded,
                            color: StitchColors.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Add Custom Item',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: StitchColors.onSurface,
                                ),
                              ),
                              Text(
                                'Add any extra stock or service pricing',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: StitchColors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    PartnerStitchLabeledField(
                      label: 'Item / Service Name *',
                      field: TextField(
                        controller: nameCtrl,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          hintText: 'e.g., Desi Cow Ghee',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: PartnerStitchLabeledField(
                            label: 'Unit',
                            field: TextField(
                              controller: unitCtrl,
                              decoration: const InputDecoration(
                                hintText: '1 kg / 1 pc',
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: PartnerStitchLabeledField(
                            label: 'Price (₹) *',
                            field: TextField(
                              controller: priceCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                prefixText: '₹ ',
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 46,
                            child: OutlinedButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: StitchColors.onSurfaceVariant,
                                side: const BorderSide(
                                  color: StitchColors.outlineVariant,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                              child: const Text(
                                'Cancel',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 46,
                            child: PartnerStitchPrimaryButton(
                              label: 'Add Item',
                              onPressed: () => Navigator.pop(ctx, true),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (ok == true &&
        nameCtrl.text.trim().isNotEmpty &&
        (double.tryParse(priceCtrl.text.trim()) ?? 0) > 0) {
      setState(() {
        final idx = _items.length;
        _items.add({
          'id': null,
          'name': nameCtrl.text.trim(),
          'unit':
              unitCtrl.text.trim().isNotEmpty ? unitCtrl.text.trim() : '1 pc',
          'default_price': double.parse(priceCtrl.text.trim()),
        });
        _selected[idx] = true;
        _priceCtrls[idx] = TextEditingController(
          text: double.parse(priceCtrl.text.trim()).toStringAsFixed(0),
        );
      });
    }
  }

  Future<void> _submitStore() async {
    if (_submitting) return;
    final chosenProducts = <Map<String, dynamic>>[];
    for (var i = 0; i < _items.length; i++) {
      if (_selected[i] != true) continue;
      final basePrice = double.tryParse(_priceCtrls[i]?.text.trim() ?? '') ?? 0;
      if (basePrice <= 0) continue;
      chosenProducts.add({
        if (_items[i]['id'] != null) 'masterProductId': _items[i]['id'],
        'name': _items[i]['name'],
        'unit': _items[i]['unit'],
        'price': basePrice,
        'inStock': true,
      });
    }

    if (chosenProducts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select at least one catalog item with a valid price.'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }

    setState(() => _submitting = true);

    try {
      final auth = context.read<AuthProvider>();
      final kycSt = (auth.user?.kycStatus ?? 'none').toLowerCase();
      final needsKyc =
          kycSt != 'verified' && kycSt != 'approved' && kycSt != 'pending';

      final cleanPhone = widget.ownerPhone.trim();
      if (cleanPhone.isNotEmpty &&
          cleanPhone != (auth.user?.phone ?? '').trim()) {
        await auth.updateProfile(phone: cleanPhone);
      }

      final Map<String, dynamic> createRes;
      if (_submittedStoreId != null) {
        createRes = {
          'storeId': _submittedStoreId,
          'store': {'id': _submittedStoreId}
        };
      } else {
        createRes = await PartnerApiService.createStore(
          ownerName: widget.ownerName,
          storeName: widget.storeName,
          category: widget.storeCategory,
          address: widget.address,
          pincode: widget.pincode,
          lat: widget.lat,
          lng: widget.lng,
          gstEnabled: widget.gstEnabled,
          gstNumber: widget.gstNumber,
          gstRate: widget.gstRate,
          storeOwnerPhoto: widget.storeOwnerPhotoDataUri,
          products: chosenProducts,
          garageVehicleTypes: widget.garageVehicleTypes,
        );
        final createdId = parseSafeInt(
          createRes['storeId'] ??
              (createRes['store'] is Map ? createRes['store']['id'] : null),
        );
        if (createdId != null && createdId > 0) {
          _submittedStoreId = createdId;
        }
      }
      await PartnerApiService.saveLocalPartnerState(
        category: 'store',
        subcategory: widget.storeCategory,
        status: needsKyc ? 'none' : 'pending',
        step: needsKyc ? 'kyc' : 'pending',
        address: widget.address,
        pincode: widget.pincode,
      );
      if (!mounted) return;
      setState(() => _submitting = false);

      if (widget.storeCategory.toLowerCase() != 'garage') {
        final wantUpgrade = await StoreTrialActivatedDialog.show(
          context,
          storeName: widget.storeName,
        );
        if (!mounted) return;
        if (wantUpgrade == true) {
          final storeMap = createRes['store'] is Map
              ? Map<String, dynamic>.from(createRes['store'] as Map)
              : <String, dynamic>{};
          final createdStoreId =
              parseSafeInt(createRes['storeId'] ?? storeMap['id']) ?? 0;
          if (createdStoreId > 0) {
            final sub = storeMap['subscription'] is Map
                ? Map<String, dynamic>.from(storeMap['subscription'] as Map)
                : <String, dynamic>{
                    'status': 'trial',
                    'plan': 'trial',
                    'daysLeftInTrial': 90,
                    'canDismissPopup': true,
                  };
            await StoreSubscriptionDialog.show(
              context,
              storeId: createdStoreId,
              storeName: widget.storeName,
              subscription: sub,
            );
            if (!mounted) return;
          } else {
            await context.push('/partner-account-settings');
            if (!mounted) return;
          }
        }
      }

      if (needsKyc) {
        await context.push('/kyc');
        if (!mounted) return;
        await auth.refreshUser();
        final updatedKyc = (auth.user?.kycStatus ?? 'none').toLowerCase();
        if (updatedKyc == 'pending' ||
            updatedKyc == 'verified' ||
            updatedKyc == 'approved') {
          if (mounted) {
            context.go('/partner-verification-pending',
                extra: formatPartnerSubcategoryLabel(widget.storeCategory));
          }
        }
        return;
      }

      await auth.refreshUser();
      if (mounted) {
        context.go('/partner-verification-pending',
            extra: formatPartnerSubcategoryLabel(widget.storeCategory));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Store submission failed: $e'),
          backgroundColor: StitchColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isGarage = widget.storeCategory == 'garage';
    final catTitle = formatPartnerSubcategoryLabel(widget.storeCategory);
    final vTypesLabel = (widget.garageVehicleTypes != null &&
            widget.garageVehicleTypes!.isNotEmpty)
        ? widget.garageVehicleTypes!
            .map((e) =>
                e.isEmpty ? '' : '${e[0].toUpperCase()}${e.substring(1)}')
            .where((e) => e.isNotEmpty)
            .join(', ')
        : 'Bike, Scooty, Car';

    final kycSt =
        (context.watch<AuthProvider>().user?.kycStatus ?? 'none').toLowerCase();
    final needsKyc =
        kycSt != 'verified' && kycSt != 'approved' && kycSt != 'pending';
    final count = _selectedCount;
    final ctaLabel = needsKyc
        ? 'Continue to KYC Verification ($count)'
        : (isGarage
            ? 'Submit Garage Account ($count)'
            : 'Submit Store & Catalog ($count)');

    return Theme(
      data: partnerStitchThemeOverlay(context),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        },
        child: Scaffold(
          backgroundColor: StitchColors.canvas,
          body: StitchMapCanvasBackground(
            child: Column(
              children: [
                PartnerStitchHeader(
                  title: isGarage ? 'Services & Pricing' : '$catTitle Catalog',
                  showLogo: isGarage,
                  onBack: () {
                    if (Navigator.of(context).canPop()) {
                      Navigator.of(context).pop();
                    }
                  },
                  trailing: isGarage
                      ? null
                      : StitchPressScale(
                          pressedScale: 0.96,
                          onTap: _addCustomItemDialog,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: StitchColors.surfaceLow,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: StitchColors.outlineVariant,
                              ),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.add_rounded,
                                  size: 16,
                                  color: StitchColors.primary,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  'Custom',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: StitchColors.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                ),

                // Instruction Banner
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                  child: StitchFadeSlideIn(
                    child: PartnerStitchCard(
                      padding: const EdgeInsets.all(12),
                      borderColor: StitchColors.primaryContainer
                          .withValues(alpha: 0.4),
                      child: Row(
                        children: [
                          Icon(
                            isGarage
                                ? Icons.build_circle_outlined
                                : Icons.inventory_2_outlined,
                            size: 18,
                            color: StitchColors.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              isGarage
                                  ? 'Services & fixed market rates you will provide as per Poster app ($vTypesLabel).'
                                  : widget.gstEnabled
                                      ? 'Select items & set base prices. +${widget.gstRate.toStringAsFixed(0)}% GST (${widget.gstNumber}) applies at checkout.'
                                      : 'Select items available in your $catTitle and set your selling price.',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: StitchColors.onSurface,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                Expanded(
                  child: _loading
                      ? const Center(
                          child: CircularProgressIndicator(
                            color: StitchColors.primary,
                          ),
                        )
                      : isGarage
                          ? GridView.builder(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                                childAspectRatio: 0.88,
                              ),
                              itemCount: _items.length,
                              itemBuilder: (_, i) {
                                final item = _items[i];
                                final nm = item['name'].toString();
                                final def = double.tryParse(
                                        item['default_price']?.toString() ??
                                            '0') ??
                                    0;
                                final nmLow = nm.toLowerCase();
                                final vBadge = nmLow.startsWith('bike ')
                                    ? 'Bike'
                                    : nmLow.startsWith('scooty ')
                                        ? 'Scooty'
                                        : nmLow.startsWith('car ')
                                            ? 'Car'
                                            : 'All';
                                return PartnerStitchCard(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          StoreProductThumbnail(
                                            storeCategory: 'garage',
                                            item: item,
                                            size: 46,
                                            borderRadius: 10,
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: StitchColors.surfaceLow,
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              border: Border.all(
                                                color:
                                                    StitchColors.outlineVariant,
                                              ),
                                            ),
                                            child: Text(
                                              vBadge,
                                              style: const TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w600,
                                                color: StitchColors.primary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const Spacer(),
                                      Text(
                                        nm,
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          height: 1.25,
                                          fontWeight: FontWeight.w600,
                                          color: StitchColors.onSurface,
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Text(
                                        '₹${def.toStringAsFixed(0)}',
                                        style: const TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w700,
                                          color: StitchColors.primary,
                                          fontFeatures: [
                                            FontFeature.tabularFigures()
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            )
                          : Builder(
                              builder: (context) {
                                final cats = <String>{'All'};
                                for (final it in _items) {
                                  cats.add(storeProductCategoryLabel(
                                      it, widget.storeCategory));
                                }
                                final activeCat = cats.contains(_selectedCat)
                                    ? _selectedCat
                                    : 'All';
                                final q = _searchQuery.trim().toLowerCase();
                                final visibleIndices = <int>[
                                  for (var i = 0; i < _items.length; i++)
                                    if ((activeCat == 'All' ||
                                            storeProductCategoryLabel(_items[i],
                                                    widget.storeCategory) ==
                                                activeCat) &&
                                        (q.isEmpty ||
                                            _items[i]['name']
                                                .toString()
                                                .toLowerCase()
                                                .contains(q)))
                                      i,
                                ];

                                return Column(
                                  children: [
                                    // Pill Search Bar
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          16, 0, 16, 10),
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: StitchColors.surfaceLowest,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          boxShadow:
                                              StitchColors.softCardShadow,
                                        ),
                                        child: TextField(
                                          onChanged: (v) =>
                                              setState(() => _searchQuery = v),
                                          decoration: InputDecoration(
                                            filled: true,
                                            fillColor:
                                                StitchColors.surfaceLowest,
                                            hintText:
                                                'Search $catTitle items...',
                                            prefixIcon: const Icon(
                                              Icons.search_rounded,
                                              size: 20,
                                              color: StitchColors.primary,
                                            ),
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 11,
                                            ),
                                            border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              borderSide: const BorderSide(
                                                color:
                                                    StitchColors.outlineVariant,
                                              ),
                                            ),
                                            enabledBorder: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              borderSide: const BorderSide(
                                                color:
                                                    StitchColors.outlineVariant,
                                              ),
                                            ),
                                            focusedBorder: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              borderSide: const BorderSide(
                                                color: StitchColors.primary,
                                                width: 1.5,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),

                                    // Category Chips
                                    if (cats.length > 1)
                                      SizedBox(
                                        height: 36,
                                        child: ListView(
                                          scrollDirection: Axis.horizontal,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 16,
                                          ),
                                          children: cats.map((c) {
                                            final sel = c == activeCat;
                                            final chipLabel = c == 'All'
                                                ? 'All (${_items.length})'
                                                : c;
                                            return Padding(
                                              padding: const EdgeInsets.only(
                                                  right: 8),
                                              child: StitchPressScale(
                                                pressedScale: 0.96,
                                                onTap: () => setState(
                                                    () => _selectedCat = c),
                                                child: AnimatedContainer(
                                                  duration: const Duration(
                                                      milliseconds: 120),
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 12,
                                                    vertical: 6,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    gradient: sel
                                                        ? StitchColors
                                                            .cobaltGradient
                                                        : null,
                                                    color: sel
                                                        ? null
                                                        : StitchColors
                                                            .surfaceLowest,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            999),
                                                    border: sel
                                                        ? null
                                                        : Border.all(
                                                            color: StitchColors
                                                                .outlineVariant,
                                                          ),
                                                  ),
                                                  child: Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      if (sel) ...[
                                                        const Icon(
                                                          Icons.check_rounded,
                                                          size: 14,
                                                          color: Colors.white,
                                                        ),
                                                        const SizedBox(
                                                            width: 4),
                                                      ],
                                                      Text(
                                                        chipLabel,
                                                        style: TextStyle(
                                                          fontSize: 12,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: sel
                                                              ? Colors.white
                                                              : StitchColors
                                                                  .onSurface,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            );
                                          }).toList(),
                                        ),
                                      ),
                                    const SizedBox(height: 10),

                                    // Catalog Checklist Rows
                                    Expanded(
                                      child: visibleIndices.isEmpty
                                          ? const Center(
                                              child: Text(
                                                'No matching catalog items.',
                                                style: TextStyle(
                                                  color: StitchColors
                                                      .onSurfaceVariant,
                                                ),
                                              ),
                                            )
                                          : ListView.builder(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                      16, 2, 16, 20),
                                              itemCount: visibleIndices.length,
                                              itemBuilder: (_, idx) {
                                                final i = visibleIndices[idx];
                                                final item = _items[i];
                                                final checked =
                                                    _selected[i] == true;
                                                final ctrl = _priceCtrls[i]!;
                                                final baseVal = double.tryParse(
                                                        ctrl.text.trim()) ??
                                                    0;
                                                final withGst =
                                                    widget.gstEnabled
                                                        ? baseVal *
                                                            (1 +
                                                                widget.gstRate /
                                                                    100.0)
                                                        : baseVal;

                                                return Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          bottom: 8),
                                                  child: InkWell(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            20),
                                                    onTap: () => setState(() =>
                                                        _selected[i] =
                                                            !checked),
                                                    child: AnimatedContainer(
                                                      duration: const Duration(
                                                          milliseconds: 120),
                                                      padding:
                                                          const EdgeInsets.all(
                                                              12),
                                                      decoration: BoxDecoration(
                                                        color: StitchColors
                                                            .surfaceLowest,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(20),
                                                        border: Border.all(
                                                          color: checked
                                                              ? StitchColors
                                                                  .primary
                                                              : StitchColors
                                                                  .outlineVariant,
                                                          width:
                                                              checked ? 2 : 1,
                                                        ),
                                                        boxShadow: StitchColors
                                                            .softCardShadow,
                                                      ),
                                                      child: Row(
                                                        children: [
                                                          SizedBox(
                                                            width: 24,
                                                            height: 24,
                                                            child: Checkbox(
                                                              value: checked,
                                                              visualDensity:
                                                                  VisualDensity
                                                                      .compact,
                                                              materialTapTargetSize:
                                                                  MaterialTapTargetSize
                                                                      .shrinkWrap,
                                                              onChanged: (v) =>
                                                                  setState(() =>
                                                                      _selected[
                                                                              i] =
                                                                          v ==
                                                                              true),
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                              width: 8),
                                                          StoreProductThumbnail(
                                                            storeCategory: widget
                                                                .storeCategory,
                                                            item: item,
                                                            size: 44,
                                                            borderRadius: 8,
                                                          ),
                                                          const SizedBox(
                                                              width: 10),
                                                          Expanded(
                                                            child: Column(
                                                              crossAxisAlignment:
                                                                  CrossAxisAlignment
                                                                      .start,
                                                              children: [
                                                                Text(
                                                                  item['name']
                                                                      .toString(),
                                                                  maxLines: 2,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                  style:
                                                                      const TextStyle(
                                                                    fontSize:
                                                                        14,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    color: StitchColors
                                                                        .onSurface,
                                                                  ),
                                                                ),
                                                                const SizedBox(
                                                                    height: 2),
                                                                Text(
                                                                  'Unit: ${item['unit']}${widget.gstEnabled ? ' • Incl. GST: ₹${withGst.toStringAsFixed(2)}' : ''}',
                                                                  maxLines: 2,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                  style:
                                                                      const TextStyle(
                                                                    fontSize:
                                                                        12,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    color: StitchColors
                                                                        .onSurfaceVariant,
                                                                  ),
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                              width: 8),
                                                          SizedBox(
                                                            width: 74,
                                                            child: TextField(
                                                              controller: ctrl,
                                                              keyboardType:
                                                                  TextInputType
                                                                      .number,
                                                              textAlign:
                                                                  TextAlign
                                                                      .center,
                                                              style:
                                                                  const TextStyle(
                                                                fontSize: 12.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                                color: StitchColors
                                                                    .onSurface,
                                                                fontFeatures: [
                                                                  FontFeature
                                                                      .tabularFigures()
                                                                ],
                                                              ),
                                                              onChanged: (_) =>
                                                                  setState(
                                                                      () {}),
                                                              decoration:
                                                                  InputDecoration(
                                                                prefixText: '₹',
                                                                prefixStyle:
                                                                    const TextStyle(
                                                                  fontSize:
                                                                      12.5,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                  color: StitchColors
                                                                      .onSurface,
                                                                ),
                                                                isDense: true,
                                                                filled: true,
                                                                fillColor:
                                                                    StitchColors
                                                                        .surfaceLow,
                                                                contentPadding:
                                                                    const EdgeInsets
                                                                        .symmetric(
                                                                  horizontal: 8,
                                                                  vertical: 8,
                                                                ),
                                                                border:
                                                                    OutlineInputBorder(
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              14),
                                                                  borderSide:
                                                                      const BorderSide(
                                                                    color: StitchColors
                                                                        .outlineVariant,
                                                                  ),
                                                                ),
                                                                enabledBorder:
                                                                    OutlineInputBorder(
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              14),
                                                                  borderSide:
                                                                      const BorderSide(
                                                                    color: StitchColors
                                                                        .outlineVariant,
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                );
                                              },
                                            ),
                                    ),
                                  ],
                                );
                              },
                            ),
                ),

                // Sticky Bottom CTA
                PartnerStitchBottomBar(
                  child: PartnerStitchPrimaryButton(
                    label: ctaLabel,
                    loading: _submitting,
                    trailingIcon: Icons.arrow_forward_rounded,
                    onPressed: _submitStore,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
