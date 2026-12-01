import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

/// A rich location suggestion result with coordinates, type, and icons.
class LocationSearchResult {
  final String title;
  final String subtitle;
  final double lat;
  final double lon;
  final String type; // 'transit', 'mall', 'hospital', 'residential', 'office', 'landmark', 'locality', 'general'

  const LocationSearchResult({
    required this.title,
    required this.subtitle,
    required this.lat,
    required this.lon,
    this.type = 'general',
  });

  String get fullAddress =>
      subtitle.isEmpty ? title : '$title, $subtitle';

  LatLng toLatLng() => LatLng(lat, lon);

  IconData get icon {
    switch (type) {
      case 'transit':
        return Icons.directions_transit;
      case 'mall':
        return Icons.shopping_bag_outlined;
      case 'hospital':
        return Icons.local_hospital_outlined;
      case 'residential':
        return Icons.apartment_outlined;
      case 'office':
        return Icons.business_outlined;
      case 'landmark':
        return Icons.account_balance_outlined;
      case 'locality':
        return Icons.location_city_outlined;
      default:
        return Icons.place_outlined;
    }
  }

  Color get iconColor {
    switch (type) {
      case 'transit':
        return const Color(0xFF0284C7); // Sky blue
      case 'mall':
        return const Color(0xFFD97706); // Amber / orange
      case 'hospital':
        return const Color(0xFFDC2626); // Red
      case 'residential':
        return const Color(0xFF059669); // Emerald
      case 'office':
        return const Color(0xFF4F46E5); // Indigo
      case 'landmark':
        return const Color(0xFF9333EA); // Purple
      case 'locality':
        return const Color(0xFF2563EB); // Royal Blue
      default:
        return const Color(0xFF6B7280); // Gray
    }
  }
}

/// Comprehensive multi-tier location search & autocomplete service:
/// Tier 1: Instant Curated Local Knowledge Base (Pune, PCMC, Maharashtra hubs)
/// Tier 2: Photon Geocoder (OSM-powered typeahead autocomplete with typo tolerance)
/// Tier 3: Nominatim (India-bounded OpenStreetMap forward geocoder)
/// Tier 4: Native Android / Google Play Services Geocoder fallback
class LocationSearchService {
  // Center of Pune
  static const LatLng defaultPuneCenter = LatLng(18.5204, 73.8567);

  /// Geocode a textual address into GPS [LatLng] coordinates.
  static Future<LatLng?> geocodeAddress(String address) async {
    final q = address.trim();
    if (q.isEmpty) return null;
    try {
      final results = await search(q);
      if (results.isNotEmpty) {
        return results.first.toLatLng();
      }
    } catch (_) {}
    try {
      final locs = await locationFromAddress(q).timeout(const Duration(seconds: 2));
      if (locs.isNotEmpty) {
        return LatLng(locs.first.latitude, locs.first.longitude);
      }
    } catch (_) {}
    return null;
  }

  /// Search for location suggestions matching [query].
  /// Returns top relevant results with zero delay for local matches + enriched online POIs.
  static Future<List<LocationSearchResult>> search(
    String query, {
    LatLng? userLocation,
    int limit = 7,
  }) async {
    final q = query.trim().toLowerCase();
    if (q.length < 2) return [];

    // 1. Instant Curated Local Matches (<5ms)
    final curatedMatches = _searchCurated(q);

    // 2. Fetch Photon and/or Nominatim online suggestions
    final onlineMatches = await _fetchOnlineSuggestions(
      query.trim(),
      userLocation: userLocation ?? defaultPuneCenter,
      limit: limit,
    );

    // 3. Fallback: Native Device Geocoding if online is sparse
    List<LocationSearchResult> nativeMatches = [];
    if (curatedMatches.isEmpty && onlineMatches.isEmpty) {
      nativeMatches = await _fetchNativeGeocode(query.trim());
    }

    // 4. Merge and deduplicate by proximity (<250m) or identical title
    final combined = <LocationSearchResult>[];

    void addIfUnique(LocationSearchResult item) {
      for (final existing in combined) {
        if (existing.title.toLowerCase() == item.title.toLowerCase()) return;
        final d = _approxDistanceMeters(existing.lat, existing.lon, item.lat, item.lon);
        if (d < 250) return;
      }
      combined.add(item);
    }

    // Prioritize high-accuracy curated matches
    for (final c in curatedMatches) {
      addIfUnique(c);
      if (combined.length >= limit) return combined;
    }

    for (final o in onlineMatches) {
      addIfUnique(o);
      if (combined.length >= limit) return combined;
    }

    for (final n in nativeMatches) {
      addIfUnique(n);
      if (combined.length >= limit) return combined;
    }

    return combined;
  }

  /// Instant local curated search across hundreds of Pune / Maharashtra locations
  static List<LocationSearchResult> _searchCurated(String q) {
    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return [];

    final matched = <_ScoredResult>[];

    for (final item in _curatedLocations) {
      int score = 0;
      final titleLower = item.title.toLowerCase();
      final subLower = item.subtitle.toLowerCase();
      final allKeys = [...item.keywords, titleLower, subLower];

      bool allTokensMatched = true;
      for (final t in tokens) {
        bool tokenFound = false;
        for (final k in allKeys) {
          if (k == t) {
            score += 10;
            tokenFound = true;
          } else if (k.startsWith(t)) {
            score += 6;
            tokenFound = true;
          } else if (k.contains(t)) {
            score += 3;
            tokenFound = true;
          }
        }
        if (!tokenFound) {
          allTokensMatched = false;
          break;
        }
      }

      if (allTokensMatched) {
        if (titleLower.startsWith(tokens.first)) score += 5;
        matched.add(_ScoredResult(item.toResult(), score));
      }
    }

    matched.sort((a, b) => b.score.compareTo(a.score));
    return matched.map((m) => m.result).take(6).toList();
  }

  /// Photon geocoder query (specifically optimized for search-as-you-type)
  static Future<List<LocationSearchResult>> _fetchOnlineSuggestions(
    String query, {
    required LatLng userLocation,
    int limit = 7,
  }) async {
    final results = <LocationSearchResult>[];

    try {
      final uri = Uri.parse(
        'https://photon.komoot.io/api/?q=${Uri.encodeComponent(query)}'
        '&lat=${userLocation.latitude}&lon=${userLocation.longitude}&limit=$limit',
      );

      final resp = await http.get(uri, headers: {
        'User-Agent': 'Workmate4u/1.0 (com.workmate4u.workmate4u)',
        'Accept': 'application/json',
      }).timeout(const Duration(seconds: 4));

      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final features = data['features'] as List<dynamic>? ?? [];

        for (final f in features) {
          final props = f['properties'] as Map<String, dynamic>? ?? {};
          final geom = f['geometry'] as Map<String, dynamic>? ?? {};
          final coords = geom['coordinates'] as List<dynamic>?;
          if (coords == null || coords.length < 2) continue;

          final lon = (coords[0] as num).toDouble();
          final lat = (coords[1] as num).toDouble();

          final name = (props['name'] as String?)?.trim() ??
              (props['street'] as String?)?.trim() ??
              '';
          if (name.isEmpty) continue;

          // Assemble subtitle
          final localityParts = <String>[];
          final street = props['street'] as String?;
          final district = (props['district'] ?? props['county'] ?? props['city']) as String?;
          final state = props['state'] as String?;

          if (street != null && street.isNotEmpty && street != name) {
            localityParts.add(street);
          }
          if (district != null && district.isNotEmpty) {
            localityParts.add(district);
          }
          if (state != null && state.isNotEmpty) {
            localityParts.add(state);
          }

          final subtitle = localityParts.join(', ');
          final osmVal = (props['osm_value'] as String?)?.toLowerCase() ?? '';
          final osmKey = (props['osm_key'] as String?)?.toLowerCase() ?? '';

          final type = _detectType(osmVal, osmKey, name);

          results.add(LocationSearchResult(
            title: name,
            subtitle: subtitle.isEmpty ? 'India' : subtitle,
            lat: lat,
            lon: lon,
            type: type,
          ));
        }
      }
    } catch (_) {}

    // If Photon failed or returned very few results, fallback to Nominatim with India bias
    if (results.length < 3) {
      try {
        final nomUri = Uri.https('nominatim.openstreetmap.org', '/search', {
          'q': query,
          'format': 'json',
          'limit': '5',
          'countrycodes': 'in',
          'viewbox': '73.5,18.8,74.2,18.3',
          'bounded': '0',
          'addressdetails': '1',
        });

        final nomResp = await http.get(nomUri, headers: {
          'User-Agent': 'Workmate4u/1.0 (com.workmate4u.workmate4u)',
          'Accept-Language': 'en',
        }).timeout(const Duration(seconds: 4));

        if (nomResp.statusCode == 200) {
          final items = jsonDecode(nomResp.body) as List<dynamic>;
          for (final it in items) {
            final m = it as Map<String, dynamic>;
            final dispName = (m['display_name'] as String?) ?? '';
            final lat = double.tryParse(m['lat']?.toString() ?? '');
            final lon = double.tryParse(m['lon']?.toString() ?? '');
            if (lat == null || lon == null || dispName.isEmpty) continue;

            final parts = dispName.split(',');
            final title = parts.first.trim();
            final subtitle = parts.skip(1).take(3).map((s) => s.trim()).join(', ');
            final type = (m['type'] as String?) ?? 'general';

            results.add(LocationSearchResult(
              title: title,
              subtitle: subtitle,
              lat: lat,
              lon: lon,
              type: _detectType(type, '', title),
            ));
          }
        }
      } catch (_) {}
    }

    return results;
  }

  /// Device Native Google Play Services Geocoder fallback
  static Future<List<LocationSearchResult>> _fetchNativeGeocode(String query) async {
    final list = <LocationSearchResult>[];
    try {
      final locs = await locationFromAddress('$query, Pune, Maharashtra, India')
          .timeout(const Duration(seconds: 3));
      for (final l in locs.take(2)) {
        list.add(LocationSearchResult(
          title: query,
          subtitle: 'Pune, Maharashtra',
          lat: l.latitude,
          lon: l.longitude,
          type: 'general',
        ));
      }
    } catch (_) {}
    return list;
  }

  static String _detectType(String osmVal, String osmKey, String name) {
    final lowerName = name.toLowerCase();

    if (osmVal.contains('station') ||
        osmVal.contains('subway') ||
        osmVal.contains('bus') ||
        osmVal.contains('airport') ||
        osmVal.contains('aerodrome') ||
        lowerName.contains('metro') ||
        lowerName.contains('railway') ||
        lowerName.contains('station') ||
        lowerName.contains('bus stand') ||
        lowerName.contains('airport')) {
      return 'transit';
    }
    if (osmVal.contains('mall') ||
        osmVal.contains('supermarket') ||
        osmVal.contains('shop') ||
        lowerName.contains('mall') ||
        lowerName.contains('marketcity') ||
        lowerName.contains('dmart') ||
        lowerName.contains('croma')) {
      return 'mall';
    }
    if (osmVal.contains('hospital') ||
        osmVal.contains('clinic') ||
        osmVal.contains('doctors') ||
        lowerName.contains('hospital') ||
        lowerName.contains('clinic')) {
      return 'hospital';
    }
    if (osmVal.contains('apartment') ||
        osmVal.contains('residential') ||
        lowerName.contains('society') ||
        lowerName.contains('apartments') ||
        lowerName.contains('residency') ||
        lowerName.contains('park town')) {
      return 'residential';
    }
    if (osmVal.contains('commercial') ||
        osmVal.contains('office') ||
        osmVal.contains('industrial') ||
        lowerName.contains('tech park') ||
        lowerName.contains('cybercity') ||
        lowerName.contains('eon') ||
        lowerName.contains('it park') ||
        lowerName.contains('infotech')) {
      return 'office';
    }
    if (osmVal.contains('attraction') ||
        osmVal.contains('monument') ||
        osmVal.contains('tourism') ||
        lowerName.contains('fort') ||
        lowerName.contains('wada') ||
        lowerName.contains('palace') ||
        lowerName.contains('temple')) {
      return 'landmark';
    }
    if (osmVal.contains('suburb') ||
        osmVal.contains('locality') ||
        osmVal.contains('neighbourhood') ||
        osmVal.contains('village') ||
        osmVal.contains('city')) {
      return 'locality';
    }
    return 'general';
  }

  static double _approxDistanceMeters(double lat1, double lon1, double lat2, double lon2) {
    const p = 0.017453292519943295;
    final a = 0.5 -
        cos((lat2 - lat1) * p) / 2 +
        cos(lat1 * p) * cos(lat2 * p) * (1 - cos((lon2 - lon1) * p)) / 2;
    return 12742000 * asin(sqrt(a)); // meters
  }

  // ── Curated Pune, PCMC & Maharashtra Database ───────────────────────────
  static final List<_CuratedLocation> _curatedLocations = [
    // ── Localities & Suburbs ──
    _CuratedLocation('Hinjewadi Phase 1', 'Rajiv Gandhi Infotech Park, Pune', 18.5913, 73.7389, 'office', ['hinjewadi', 'hinjawadi', 'phase 1', 'it park']),
    _CuratedLocation('Hinjewadi Phase 2', 'Rajiv Gandhi Infotech Park, Pune', 18.5880, 73.7120, 'office', ['hinjewadi', 'hinjawadi', 'phase 2', 'wipro']),
    _CuratedLocation('Hinjewadi Phase 3', 'Rajiv Gandhi Infotech Park, Pune', 18.5775, 73.6930, 'office', ['hinjewadi', 'hinjawadi', 'phase 3', 'tcs', 'techzone']),
    _CuratedLocation('Wakad', 'Pimpri-Chinchwad, Pune', 18.5987, 73.7660, 'locality', ['wakad', 'dange chowk', 'bhumkar', 'kaspate vasti']),
    _CuratedLocation('Baner', 'Pune, Maharashtra', 18.5590, 73.7868, 'locality', ['baner', 'baner road', 'pashan link road']),
    _CuratedLocation('Balewadi High Street', 'Balewadi, Pune', 18.5750, 73.7712, 'locality', ['balewadi', 'high street', 'stadium']),
    _CuratedLocation('Aundh', 'Pune, Maharashtra', 18.5602, 73.8031, 'locality', ['aundh', 'parihar chowk', 'iti road', 'bremen']),
    _CuratedLocation('Pashan', 'Pune, Maharashtra', 18.5385, 73.7929, 'locality', ['pashan', 'pashan lake', 'sus road']),
    _CuratedLocation('Bavdhan', 'Pune, Maharashtra', 18.5143, 73.7684, 'locality', ['bavdhan', 'chandani chowk', 'nda road']),
    _CuratedLocation('Kothrud', 'Paud Road, Pune', 18.5074, 73.8077, 'locality', ['kothrud', 'paud road', 'karve road', 'vanaz']),
    _CuratedLocation('Karve Nagar', 'Pune, Maharashtra', 18.4895, 73.8160, 'locality', ['karve nagar', 'hingne', 'cummins']),
    _CuratedLocation('Deccan Gymkhana', 'Pune, Maharashtra', 18.5167, 73.8417, 'locality', ['deccan', 'gymkhana', 'goodluck chowk']),
    _CuratedLocation('FC Road', 'Fergusson College Road, Shivajinagar, Pune', 18.5221, 73.8412, 'locality', ['fc road', 'fergusson', 'gokhale path']),
    _CuratedLocation('JM Road', 'Jangali Maharaj Road, Shivajinagar, Pune', 18.5240, 73.8475, 'locality', ['jm road', 'jangali maharaj']),
    _CuratedLocation('Shivaji Nagar', 'Pune, Maharashtra', 18.5314, 73.8446, 'locality', ['shivajinagar', 'shivaji nagar', 'coep', 'simla office']),
    _CuratedLocation('Pune Camp', 'Pune Cantonment, MG Road, Pune', 18.5140, 73.8780, 'locality', ['camp', 'mg road', 'cantonment', 'east street']),
    _CuratedLocation('Koregaon Park (KP)', 'Pune, Maharashtra', 18.5362, 73.8940, 'locality', ['koregaon park', 'kp', 'north main road', 'osho']),
    _CuratedLocation('Kalyani Nagar', 'Pune, Maharashtra', 18.5477, 73.9034, 'locality', ['kalyani nagar', 'joggers park', 'cerebrum']),
    _CuratedLocation('Viman Nagar', 'Pune, Maharashtra', 18.5679, 73.9143, 'locality', ['viman nagar', 'symbiosis', 'clover park']),
    _CuratedLocation('Kharadi', 'Pune, Maharashtra', 18.5516, 73.9349, 'locality', ['kharadi', 'eon', 'wtc', 'world trade center']),
    _CuratedLocation('Magarpatta City', 'Hadapsar, Pune', 18.5089, 73.9260, 'locality', ['magarpatta', 'cybercity', 'destination centre']),
    _CuratedLocation('Hadapsar', 'Pune, Maharashtra', 18.5089, 73.9260, 'locality', ['hadapsar', 'gadital', 'saswad road']),
    _CuratedLocation('Fatima Nagar', 'Wanowrie, Pune', 18.5030, 73.8990, 'locality', ['fatima nagar', 'wanowrie']),
    _CuratedLocation('NIBM Road', 'Kondhwa, Pune', 18.4790, 73.8970, 'locality', ['nibm', 'nibm road', 'salunke vihar']),
    _CuratedLocation('Kondhwa', 'Pune, Maharashtra', 18.4746, 73.8860, 'locality', ['kondhwa', 'lullanagar', 'khadi machine']),
    _CuratedLocation('Undri', 'Pune, Maharashtra', 18.4550, 73.9090, 'locality', ['undri', 'pisoli', 'corinthian']),
    _CuratedLocation('Bibvewadi', 'Pune, Maharashtra', 18.4770, 73.8640, 'locality', ['bibvewadi', 'market yard', 'salisbury park']),
    _CuratedLocation('Katraj', 'Pune, Maharashtra', 18.4575, 73.8508, 'locality', ['katraj', 'snake park', 'bharati vidyapeeth']),
    _CuratedLocation('Ambegaon BK', 'Katraj, Pune', 18.4520, 73.8370, 'locality', ['ambegaon', 'dhankawadi']),
    _CuratedLocation('Sinhagad Road', 'Pune, Maharashtra', 18.4750, 73.8250, 'locality', ['sinhagad road', 'anand nagar', 'manik baug']),
    _CuratedLocation('Dhayari', 'Sinhagad Road, Pune', 18.4480, 73.8180, 'locality', ['dhayari', 'dhayari phata', 'nanded city']),
    _CuratedLocation('Warje', 'Pune, Maharashtra', 18.4816, 73.7963, 'locality', ['warje', 'warje malwadi', 'mai mangeshkar']),
    _CuratedLocation('Pimpri', 'PCMC, Pune', 18.6279, 73.8009, 'locality', ['pimpri', 'pcmc', 'finolex']),
    _CuratedLocation('Chinchwad', 'PCMC, Pune', 18.6298, 73.7997, 'locality', ['chinchwad', 'chaphekar chowk', 'elpro']),
    _CuratedLocation('Bhosari', 'MIDC, PCMC, Pune', 18.6247, 73.8468, 'locality', ['bhosari', 'midc', 'landewadi']),
    _CuratedLocation('Moshi', 'PCMC, Pune', 18.6750, 73.8436, 'locality', ['moshi', 'spine road', 'toll plaza']),
    _CuratedLocation('Nigdi', 'Pradhikaran, PCMC, Pune', 18.6548, 73.7684, 'locality', ['nigdi', 'pradhikaran', 'bhakti shakti']),
    _CuratedLocation('Akurdi', 'PCMC, Pune', 18.6493, 73.7707, 'locality', ['akurdi', 'railway station', 'dy patil']),
    _CuratedLocation('Ravet', 'PCMC, Pune', 18.6310, 73.7350, 'locality', ['ravet', 'brts', 'shinde vasti']),
    _CuratedLocation('Punawale', 'PCMC, Pune', 18.6250, 73.7380, 'locality', ['punawale', 'kate wasti']),
    _CuratedLocation('Tathawade', 'PCMC, Pune', 18.6180, 73.7480, 'locality', ['tathawade', 'jspm', 'dange chowk']),
    _CuratedLocation('Wagholi', 'Nagar Road, Pune', 18.5808, 73.9804, 'locality', ['wagholi', 'baif road', 'ivy estate']),
    _CuratedLocation('Lohegaon', 'Pune, Maharashtra', 18.5910, 73.9290, 'locality', ['lohegaon', 'dhanori', 'airport road']),
    _CuratedLocation('Dhanori', 'Pune, Maharashtra', 18.5820, 73.8960, 'locality', ['dhanori', 'tingre nagar', 'vishrantwadi']),
    _CuratedLocation('Vishrantwadi', 'Pune, Maharashtra', 18.5680, 73.8760, 'locality', ['vishrantwadi', 'alandi road']),
    _CuratedLocation('Yerwada', 'Pune, Maharashtra', 18.5520, 73.8820, 'locality', ['yerwada', 'shastri nagar', 'commerzone']),
    _CuratedLocation('Pimple Saudagar', 'PCMC, Pune', 18.5980, 73.7910, 'locality', ['pimple saudagar', 'kokane chowk', 'shivar garden']),
    _CuratedLocation('Pimple Nilakh', 'PCMC, Pune', 18.5810, 73.7840, 'locality', ['pimple nilakh', 'vishal nagar']),
    _CuratedLocation('Pimple Gurav', 'PCMC, Pune', 18.5870, 73.8180, 'locality', ['pimple gurav', 'kashid park']),
    _CuratedLocation('Thergaon', 'PCMC, Pune', 18.6140, 73.7760, 'locality', ['thergaon', 'dange chowk', 'aditya birla']),

    // ── IT Parks & Corporate Hubs ──
    _CuratedLocation('EON Free Zone IT Park', 'Kharadi, Pune', 18.5516, 73.9480, 'office', ['eon', 'kharadi', 'eon it park', 'free zone']),
    _CuratedLocation('World Trade Center (WTC)', 'Kharadi, Pune', 18.5535, 73.9430, 'office', ['wtc', 'world trade center', 'kharadi']),
    _CuratedLocation('Cybercity Magarpatta', 'Magarpatta City, Hadapsar, Pune', 18.5140, 73.9310, 'office', ['cybercity', 'magarpatta it park']),
    _CuratedLocation('SP Infocity', 'Saswad Road, Fursungi, Pune', 18.4830, 73.9630, 'office', ['sp infocity', 'fursungi', 'accenture']),
    _CuratedLocation('Panchshil Tech Park', 'Viman Nagar, Pune', 18.5610, 73.9110, 'office', ['panchshil tech park', 'viman nagar']),
    _CuratedLocation('Commerzone IT Park', 'Yerwada, Pune', 18.5620, 73.8740, 'office', ['commerzone', 'yerwada']),
    _CuratedLocation('ICC Trade Tower', 'Senapati Bapat Road, Shivajinagar, Pune', 18.5330, 73.8320, 'office', ['icc trade tower', 'sb road', 'marriott']),
    _CuratedLocation('Embassy TechZone', 'Hinjewadi Phase 2, Pune', 18.5880, 73.7120, 'office', ['embassy', 'techzone', 'hinjewadi phase 2']),
    _CuratedLocation('Quadron Business Park', 'Hinjewadi Phase 2, Pune', 18.5890, 73.7080, 'office', ['quadron', 'hinjewadi phase 2']),

    // ── Malls & Shopping Centers ──
    _CuratedLocation('Phoenix Marketcity', 'Viman Nagar Road, Pune', 18.5620, 73.9167, 'mall', ['phoenix', 'marketcity', 'viman nagar', 'mall']),
    _CuratedLocation('Amanora Mall', 'Hadapsar, Pune', 18.5178, 73.9440, 'mall', ['amanora', 'mall', 'hadapsar', 'town']),
    _CuratedLocation('Seasons Mall', 'Magarpatta City, Hadapsar, Pune', 18.5089, 73.9260, 'mall', ['seasons', 'mall', 'magarpatta']),
    _CuratedLocation('The Pavilion Mall', 'Senapati Bapat Road, Shivajinagar, Pune', 18.5340, 73.8310, 'mall', ['pavilion', 'mall', 'sb road', 'pvr']),
    _CuratedLocation('Westend Mall', 'Aundh, Pune', 18.5615, 73.8075, 'mall', ['westend', 'mall', 'aundh', 'cinepolis']),
    _CuratedLocation('Kumar Pacific Mall', 'Shankar Sheth Road, Swargate, Pune', 18.5020, 73.8710, 'mall', ['kumar pacific', 'mall', 'swargate']),
    _CuratedLocation('Elpro City Square', 'Chinchwad, Pune', 18.6320, 73.7930, 'mall', ['elpro', 'city square', 'chinchwad mall']),
    _CuratedLocation('SGS Mall', 'Camp, MG Road, Pune', 18.5140, 73.8780, 'mall', ['sgs mall', 'camp', 'mg road']),

    // ── Transit & Transport Hubs ──
    _CuratedLocation('Pune Railway Station', 'Station Road, Pune', 18.5289, 73.8744, 'transit', ['pune station', 'railway station', 'train']),
    _CuratedLocation('Shivajinagar Railway Station', 'Shivajinagar, Pune', 18.5310, 73.8500, 'transit', ['shivajinagar station', 'railway']),
    _CuratedLocation('Swargate ST Bus Stand', 'Swargate, Pune', 18.5018, 73.8636, 'transit', ['swargate', 'bus stand', 'st stand']),
    _CuratedLocation('Pune International Airport (PNQ)', 'Lohegaon, Pune', 18.5822, 73.9197, 'transit', ['pune airport', 'pnq', 'lohegaon airport']),
    _CuratedLocation('Civil Court Metro Station', 'Shivajinagar, Pune', 18.5290, 73.8560, 'transit', ['civil court metro', 'metro station']),
    _CuratedLocation('Ruby Hall Clinic Metro Station', 'Sassoon Road, Pune', 18.5330, 73.8770, 'transit', ['ruby hall metro', 'metro station']),
    _CuratedLocation('Vanaz Metro Station', 'Kothrud, Pune', 18.5040, 73.7990, 'transit', ['vanaz metro', 'kothrud metro']),
    _CuratedLocation('PCMC Metro Station', 'Pimpri, Pune', 18.6280, 73.8010, 'transit', ['pcmc metro', 'pimpri metro']),

    // ── Hospitals ──
    _CuratedLocation('Ruby Hall Clinic', '40 Sassoon Road, Pune', 18.5327, 73.8777, 'hospital', ['ruby hall', 'clinic', 'sassoon road', 'hospital']),
    _CuratedLocation('Jehangir Hospital', 'Near Pune Station, Sassoon Road, Pune', 18.5290, 73.8750, 'hospital', ['jehangir hospital', 'pune station']),
    _CuratedLocation('Deenanath Mangeshkar Hospital', 'Erandwane, Pune', 18.5010, 73.8320, 'hospital', ['deenanath', 'mangeshkar hospital', 'erandwane']),
    _CuratedLocation('Jupiter Hospital', 'Baner Road, Baner, Pune', 18.5600, 73.7850, 'hospital', ['jupiter hospital', 'baner']),
    _CuratedLocation('Sahyadri Super Speciality Hospital', 'Deccan Gymkhana, Pune', 18.5130, 73.8370, 'hospital', ['sahyadri hospital', 'deccan', 'karve road']),
    _CuratedLocation('Manipal Hospital', 'Kharadi, Pune', 18.5490, 73.9420, 'hospital', ['manipal hospital', 'kharadi', 'columbia asia']),
    _CuratedLocation('Aditya Birla Memorial Hospital', 'Thergaon, Chinchwad, Pune', 18.6180, 73.7740, 'hospital', ['aditya birla hospital', 'chinchwad', 'thergaon']),
    _CuratedLocation('Sancheti Hospital', 'Shivajinagar, Pune', 18.5320, 73.8520, 'hospital', ['sancheti hospital', 'shivajinagar', 'orthopedic']),

    // ── Landmarks & Heritage ──
    _CuratedLocation('Shaniwar Wada', 'Bajirao Road, Kasba Peth, Pune', 18.5194, 73.8554, 'landmark', ['shaniwar wada', 'wada', 'kasba peth']),
    _CuratedLocation('Aga Khan Palace', 'Nagar Road, Kalyani Nagar, Pune', 18.5524, 73.9015, 'landmark', ['aga khan palace', 'gandhi memorial', 'nagar road']),
    _CuratedLocation('Sinhagad Fort', 'Thoptewadi, Sinhagad Ghat, Pune', 18.3663, 73.7558, 'landmark', ['sinhagad fort', 'sinhagad']),
    _CuratedLocation('Dagdusheth Halwai Ganpati Temple', 'Budhwar Peth, Pune', 18.5165, 73.8560, 'landmark', ['dagdusheth', 'ganpati temple', 'budhwar peth']),
    _CuratedLocation('Pune University (SPPU)', 'Ganeshkhind, Pune', 18.5530, 73.8240, 'landmark', ['pune university', 'sppu', 'ganeshkhind']),
    _CuratedLocation('COEP Technological University', 'Wellesley Road, Shivajinagar, Pune', 18.5290, 73.8570, 'landmark', ['coep', 'college of engineering', 'shivajinagar']),
    _CuratedLocation('Fergusson College', 'FC Road, Shivajinagar, Pune', 18.5230, 73.8380, 'landmark', ['fergusson college', 'fc road']),
    _CuratedLocation('Symbiosis International University', 'Viman Nagar, Pune', 18.5660, 73.9130, 'landmark', ['symbiosis', 'viman nagar campus']),
    _CuratedLocation('MIT World Peace University', 'Paud Road, Kothrud, Pune', 18.5170, 73.8150, 'landmark', ['mit', 'world peace university', 'kothrud']),
    _CuratedLocation('Bharati Vidyapeeth University', 'Katraj, Pune', 18.4590, 73.8540, 'landmark', ['bharati vidyapeeth', 'katraj campus']),
  ];

  static double _haversineKm(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371.0;
    final dLat = (lat2 - lat1) * pi / 180.0;
    final dLon = (lon2 - lon1) * pi / 180.0;
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(lat1 * pi / 180.0) *
            cos(lat2 * pi / 180.0) *
            sin(dLon / 2) *
            sin(dLon / 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return r * c;
  }

  static String _buildBoundingBoxPhoton(LatLng center, double radiusKm) {
    final dLat = radiusKm / 111.0;
    final cosLat = cos(center.latitude * pi / 180.0).abs().clamp(0.1, 1.0);
    final dLon = radiusKm / (111.0 * cosLat);
    final minLon = (center.longitude - dLon).toStringAsFixed(5);
    final minLat = (center.latitude - dLat).toStringAsFixed(5);
    final maxLon = (center.longitude + dLon).toStringAsFixed(5);
    final maxLat = (center.latitude + dLat).toStringAsFixed(5);
    return '$minLon,$minLat,$maxLon,$maxLat';
  }

  static String _buildViewboxNominatim(LatLng center, double radiusKm) {
    final dLat = radiusKm / 111.0;
    final cosLat = cos(center.latitude * pi / 180.0).abs().clamp(0.1, 1.0);
    final dLon = radiusKm / (111.0 * cosLat);
    final minLon = (center.longitude - dLon).toStringAsFixed(5);
    final maxLat = (center.latitude + dLat).toStringAsFixed(5);
    final maxLon = (center.longitude + dLon).toStringAsFixed(5);
    final minLat = (center.latitude - dLat).toStringAsFixed(5);
    return '$minLon,$maxLat,$maxLon,$minLat';
  }

  static const Set<String> _excludedShopOsmValues = {
    'electronics',
    'appliance',
    'mobile_phone',
    'computer',
    'clothes',
    'fashion',
    'shoes',
    'hardware',
    'furniture',
    'jewelry',
    'jewellery',
    'optician',
    'chemist',
    'pharmacy',
    'books',
    'stationery',
    'car',
    'car_repair',
    'car_parts',
    'motorcycle',
    'tyres',
    'beauty',
    'hairdresser',
    'salon',
    'cosmetics',
    'gift',
    'toys',
    'sports',
    'laundry',
    'dry_cleaning',
    'tailor',
    'travel_agency',
    'copyshop',
    'printing',
    'paint',
    'electrical',
    'pet',
    'florist',
    'alcohol',
    'wine',
    'tobacco',
  };

  /// Checks whether a store is a verified Grocery, Kirana, or Supermarket
  /// as requested: shows only stores related to grocery and kirana stores and
  /// supermarkets within 10 km radius of the delivery address.
  static bool isGroceryOrKiranaOrSupermarket(String name, String shopType, String amenity) {
    final lowerName = name.toLowerCase().trim();
    final lowerType = shopType.toLowerCase().trim();
    final lowerAmenity = amenity.toLowerCase().trim();

    // 1. Exclude non-grocery businesses (medical, hardware, salon, bakery, liquor, meat, etc.)
    if (lowerName.contains('medical') ||
        lowerName.contains('pharmacy') ||
        lowerName.contains('chemist') ||
        lowerName.contains('bakery') ||
        lowerName.contains('cake') ||
        lowerName.contains('sweet') ||
        lowerName.contains('mithai') ||
        lowerName.contains('ice cream') ||
        lowerName.contains('icecream') ||
        lowerName.contains('paan') ||
        lowerName.contains('pan shop') ||
        lowerName.contains('chicken') ||
        lowerName.contains('mutton') ||
        lowerName.contains('fish') ||
        lowerName.contains('meat') ||
        lowerName.contains('liquor') ||
        lowerName.contains('wine') ||
        lowerName.contains('tea stall') ||
        lowerName.contains('chai') ||
        lowerName.contains('florist') ||
        lowerName.contains('hardware') ||
        lowerName.contains('electrical') ||
        lowerName.contains('clothing') ||
        lowerName.contains('clothes') ||
        lowerName.contains('footwear') ||
        lowerName.contains('shoes') ||
        lowerName.contains('salon') ||
        lowerName.contains('parlour') ||
        lowerName.contains('furniture') ||
        lowerName.contains('jewel') ||
        lowerName.contains('mobile shop') ||
        lowerName.contains('repair') ||
        lowerName.contains('watch') ||
        lowerName.contains('bypass') ||
        lowerName.contains('expressway') ||
        lowerName.contains('highway') ||
        lowerName.contains('flyover') ||
        lowerName.contains('bridge')) {
      return false;
    }

    // 2. Verified shop tag types from OpenStreetMap/Google Maps
    if (lowerType == 'supermarket' ||
        lowerType == 'grocery' ||
        lowerType == 'convenience' ||
        lowerType == 'general' ||
        lowerType == 'department_store' ||
        lowerType == 'wholesale' ||
        lowerType == 'food' ||
        lowerType == 'greengrocer' ||
        lowerType == 'farm' ||
        lowerType == 'farm_produce' ||
        lowerType == 'vegetables' ||
        lowerType == 'vegetable' ||
        lowerType == 'market' ||
        lowerAmenity == 'marketplace') {
      return true;
    }

    // 2b. Name matches for Vegetable & Fruit shops & Mandis
    if (lowerName.contains('vegetable') ||
        lowerName.contains('vegetables') ||
        lowerName.contains('vegitable') ||
        lowerName.contains('vegitables') ||
        lowerName.contains('veggie') ||
        lowerName.contains('veggies') ||
        lowerName.contains('greengrocer') ||
        lowerName.contains('green grocer') ||
        lowerName.contains('sabzi') ||
        lowerName.contains('sabji') ||
        lowerName.contains('subzi') ||
        lowerName.contains('bhaji') ||
        lowerName.contains('भाजी') ||
        lowerName.contains('भाजीपाला') ||
        lowerName.contains('भाजी मार्केट') ||
        lowerName.contains('भाजी दुकान') ||
        lowerName.contains('भाजी केंद्र') ||
        lowerName.contains('भाजी स्टॉल') ||
        lowerName.contains('मंडई') ||
        lowerName.contains('mandi') ||
        lowerName.contains('tarkari') ||
        lowerName.contains('torkari') ||
        lowerName.contains('farm fresh') ||
        lowerName.contains('produce') ||
        (lowerName.contains('fruit') && lowerName.contains('vegetable'))) {
      return true;
    }

    // 3. Name matches for Kirana stores (English & Marathi/Hindi)
    if (lowerName.contains('kirana') ||
        lowerName.contains('किराणा') ||
        lowerName.contains('किराणा स्टोअर') ||
        lowerName.contains('किराणा माल') ||
        lowerName.contains('किराणा दुकान') ||
        lowerName.contains('किराना')) {
      return true;
    }

    // 4. Name matches for Grocery & Provision stores
    if (lowerName.contains('grocery') ||
        lowerName.contains('groceries') ||
        lowerName.contains('grocer') ||
        lowerName.contains('provision') ||
        lowerName.contains('provisions') ||
        lowerName.contains('general store') ||
        lowerName.contains('जनरल स्टोअर') ||
        lowerName.contains('जनरल स्टोर')) {
      return true;
    }

    // 5. Name matches for Supermarkets & Hypermarkets & Marts
    if (lowerName.contains('supermarket') ||
        lowerName.contains('super market') ||
        lowerName.contains('supermarket') ||
        lowerName.contains('hypermarket') ||
        lowerName.contains('superstore') ||
        lowerName.contains('super shopee') ||
        lowerName.contains('shopee') ||
        lowerName.contains('dmart') ||
        lowerName.contains('d-mart') ||
        lowerName.contains('d mart') ||
        lowerName.contains('reliance') ||
        lowerName.contains('smart') ||
        lowerName.contains('more') ||
        lowerName.contains('star bazaar') ||
        lowerName.contains('spencer') ||
        lowerName.contains('big bazaar') ||
        lowerName.contains('bazaar') ||
        lowerName.contains('mandi') ||
        lowerName.contains('grahak peth') ||
        lowerName.contains('peth') ||
        lowerName.contains('mart') ||
        lowerName.contains('मार्ट')) {
      return true;
    }

    // 6. Name matches for wholesale/retail grocery trading companies (e.g. Korde Trading)
    if (lowerName.contains('trading') ||
        lowerName.contains('ट्रेडिंग') ||
        lowerName.contains('korde') ||
        lowerName.contains('कोरडे') ||
        lowerName.contains('bhandar') ||
        lowerName.contains('भांडार') ||
        lowerName.contains('भंडार') ||
        lowerName.contains('traders') ||
        lowerName.contains('व्यापारी')) {
      return true;
    }

    return false;
  }

  /// Alias for backward compatibility
  static bool isAllItemsStore(String name, String shopType, String amenity) {
    return isGroceryOrKiranaOrSupermarket(name, shopType, amenity);
  }

  static bool _isValidGroceryOrVegetableStore(String rawName, String osmValue, String osmKey) {
    final lowerName = rawName.toLowerCase().trim();
    final lowerOsm = osmValue.toLowerCase().trim();
    final lowerKey = osmKey.toLowerCase().trim();

    // 1. Exclude non-shop categories, transit, religious places, residential, natural
    if (lowerKey == 'highway' ||
        lowerKey == 'place_of_worship' ||
        lowerKey == 'natural' ||
        lowerKey == 'boundary' ||
        lowerKey == 'railway' ||
        lowerKey == 'leisure') {
      return false;
    }

    if (lowerName.contains('mandir') ||
        lowerName.contains('temple') ||
        lowerName.contains('masjid') ||
        lowerName.contains('dargah') ||
        lowerName.contains('church') ||
        lowerName.contains('hospital') ||
        lowerName.contains('clinic')) {
      return false;
    }

    // Exclude road names that matched a query
    if (lowerName.endsWith(' road') ||
        lowerName.endsWith(' marg') ||
        lowerName.endsWith(' path') ||
        lowerName.endsWith(' lane') ||
        lowerName.endsWith(' chowk')) {
      return false;
    }

    // Exclude irrelevant shop types
    const excludedTypes = {
      'chemist', 'pharmacy', 'clothes', 'fashion', 'hairdresser', 'beauty',
      'car_repair', 'hardware', 'electronics', 'car', 'motorcycle', 'tyres',
      'optician', 'shoes', 'jewelry', 'jewellery', 'florist', 'bookmaker',
      'laundry', 'dry_cleaning', 'stationery', 'mobile_phone', 'furniture',
      'beverages', 'alcohol', 'wine', 'tobacco'
    };
    if (excludedTypes.contains(lowerOsm)) {
      return false;
    }

    return isGroceryOrKiranaOrSupermarket(rawName, lowerKey == 'shop' ? lowerOsm : '', lowerKey == 'amenity' ? lowerOsm : '');
  }



  /// Google Maps / Places API Key (from Google Cloud Console).
  /// Pass `--dart-define=GOOGLE_MAPS_API_KEY=YOUR_KEY` or loaded from local untracked config.
  static String googlePlacesApiKey = const String.fromEnvironment('GOOGLE_MAPS_API_KEY', defaultValue: '');
  static bool _hasAttemptedKeyLoad = false;

  /// Securely retrieves the API key from environment or local untracked config.
  static Future<String> getApiKey() async {
    if (googlePlacesApiKey.isNotEmpty) return googlePlacesApiKey;
    if (_hasAttemptedKeyLoad) return googlePlacesApiKey;
    _hasAttemptedKeyLoad = true;
    try {
      final str = await rootBundle.loadString('assets/config/env.json');
      final map = jsonDecode(str) as Map<String, dynamic>;
      final k = map['GOOGLE_MAPS_API_KEY']?.toString().trim() ?? '';
      if (k.isNotEmpty) {
        googlePlacesApiKey = k;
        return k;
      }
    } catch (_) {}
    return '';
  }

  static final Map<String, String> _reverseAddressCache = {};

  /// Reverse geocodes coordinates to a clean, real road + locality + city string.
  /// Never fabricates fake addresses or substitutes delivery areas.
  static Future<String> reverseGeocodeRoadAndSuburb(double lat, double lng) async {
    final cacheKey = '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';
    if (_reverseAddressCache.containsKey(cacheKey)) {
      return _reverseAddressCache[cacheKey]!;
    }
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': lat.toStringAsFixed(6),
        'lon': lng.toStringAsFixed(6),
        'format': 'json',
        'addressdetails': '1',
      });
      final resp = await http.get(uri, headers: {
        'User-Agent': 'Workmate4u/1.0 (com.workmate4u.workmate4u)',
        'Accept-Language': 'en',
      }).timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final addr = data['address'] as Map<String, dynamic>? ?? {};
        final road = (addr['road'] ?? addr['pedestrian'] ?? addr['footway'] ?? '').toString().trim();
        final sub = (addr['suburb'] ?? addr['neighbourhood'] ?? addr['town'] ?? addr['village'] ?? '').toString().trim();
        final city = (addr['city'] ?? addr['county'] ?? addr['state_district'] ?? '').toString().trim();
        final parts = <String>[];
        if (road.isNotEmpty) parts.add(road);
        if (sub.isNotEmpty && sub != road) parts.add(sub);
        if (city.isNotEmpty && city != sub) parts.add(city);
        final result = parts.isNotEmpty
            ? parts.join(', ')
            : (data['display_name']?.toString().split(',').take(3).join(', ').trim() ?? '');
        if (result.isNotEmpty) {
          _reverseAddressCache[cacheKey] = result;
          return result;
        }
      }
    } catch (_) {}
    return '';
  }

  /// Fetches nearby stores using official Google Places API (New & Legacy).
  static Future<List<Map<String, dynamic>>> _fetchGooglePlacesStores(
    LatLng center, {
    required double radiusKm,
    String query = 'grocery',
  }) async {
    final apiKey = (googlePlacesApiKey.isNotEmpty ? googlePlacesApiKey : await getApiKey()).trim();
    if (apiKey.isEmpty) return [];

    final radiusMeters = (radiusKm * 1000).toInt().clamp(1000, 10000);

    // 1. Google Places API (New) - v1/places:searchNearby
    try {
      final newUri = Uri.parse('https://places.googleapis.com/v1/places:searchNearby');
      final newBody = jsonEncode({
        'includedTypes': [
          'grocery_store',
          'supermarket',
          'fruit_and_vegetable_store',
          'produce_market',
          'convenience_store',
          'market',
        ],
        'locationRestriction': {
          'circle': {
            'center': {
              'latitude': center.latitude,
              'longitude': center.longitude,
            },
            'radius': radiusMeters.toDouble(),
          }
        },
        'maxResultCount': 20,
      });
      final newResp = await http.post(
        newUri,
        headers: {
          'Content-Type': 'application/json',
          'X-Goog-Api-Key': apiKey,
          'X-Goog-FieldMask': 'places.displayName,places.formattedAddress,places.shortFormattedAddress,places.location,places.rating,places.types',
        },
        body: newBody,
      ).timeout(const Duration(seconds: 6));

      if (newResp.statusCode == 200) {
        final data = jsonDecode(newResp.body) as Map<String, dynamic>;
        final places = data['places'] as List<dynamic>? ?? [];
        if (places.isNotEmpty) {
          final list = <Map<String, dynamic>>[];
          for (final p in places) {
            if (p is! Map<String, dynamic>) continue;
            final dispObj = p['displayName'] as Map<String, dynamic>? ?? {};
            final name = (dispObj['text'] as String?)?.trim() ?? '';
            if (name.isEmpty) continue;

            final loc = p['location'] as Map<String, dynamic>? ?? {};
            final lat = (loc['latitude'] as num?)?.toDouble();
            final lng = (loc['longitude'] as num?)?.toDouble();
            if (lat == null || lng == null) continue;

            final straightKm = _haversineKm(center.latitude, center.longitude, lat, lng);
            if (straightKm > radiusKm) continue;

            final address = (p['shortFormattedAddress'] ?? p['formattedAddress'] as String?) ?? 'Local Store';
            final rating = (p['rating'] as num?)?.toDouble() ?? 0.0;

            final store = _buildStoreMap(
              rawName: name,
              shopType: 'supermarket',
              amenity: 'marketplace',
              address: address,
              lat: lat,
              lng: lng,
              straightKm: straightKm,
              radiusKm: radiusKm,
              importance: (rating / 5.0).clamp(0.5, 1.0),
            );
            store['fromGoogleMaps'] = true;
            list.add(store);
          }
          if (list.isNotEmpty) return list;
        }
      }
    } catch (_) {}

    // 2. Fallback to Legacy Google Places API (nearbysearch)
    try {
      final uri = Uri.parse(
        'https://maps.googleapis.com/maps/api/place/nearbysearch/json'
        '?location=${center.latitude},${center.longitude}'
        '&radius=$radiusMeters'
        '&keyword=${Uri.encodeComponent(query)}'
        '&key=$apiKey',
      );
      final resp = await http.get(uri).timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final results = data['results'] as List<dynamic>? ?? [];

        final list = <Map<String, dynamic>>[];
        for (final r in results) {
          if (r is! Map<String, dynamic>) continue;
          final name = (r['name'] as String?)?.trim() ?? '';
          if (name.isEmpty) continue;

          final geom = r['geometry'] as Map<String, dynamic>? ?? {};
          final loc = geom['location'] as Map<String, dynamic>? ?? {};
          final lat = (loc['lat'] as num?)?.toDouble();
          final lng = (loc['lng'] as num?)?.toDouble();
          if (lat == null || lng == null) continue;

          final straightKm = _haversineKm(center.latitude, center.longitude, lat, lng);
          if (straightKm > radiusKm) continue;

          final vicinity = (r['vicinity'] as String?) ?? 'Local Store';
          final rating = (r['rating'] as num?)?.toDouble() ?? 0.0;

          final store = _buildStoreMap(
            rawName: name,
            shopType: 'supermarket',
            amenity: 'marketplace',
            address: vicinity,
            lat: lat,
            lng: lng,
            straightKm: straightKm,
            radiusKm: radiusKm,
            importance: (rating / 5.0).clamp(0.5, 1.0),
          );
          store['fromGoogleMaps'] = true;
          list.add(store);
        }
        return list;
      }
    } catch (_) {}

    return [];
  }

  /// Searches Google Places by text query (New & Legacy).
  static Future<List<Map<String, dynamic>>> _fetchGooglePlacesTextSearch(
    LatLng center,
    String query, {
    required double radiusKm,
  }) async {
    final apiKey = (googlePlacesApiKey.isNotEmpty ? googlePlacesApiKey : await getApiKey()).trim();
    if (apiKey.isEmpty) return [];

    final radiusMeters = (radiusKm * 1000).toInt().clamp(1000, 10000);

    // 1. Places API (New) - v1/places:searchText
    try {
      final newUri = Uri.parse('https://places.googleapis.com/v1/places:searchText');
      final newBody = jsonEncode({
        'textQuery': query,
        'locationBias': {
          'circle': {
            'center': {
              'latitude': center.latitude,
              'longitude': center.longitude,
            },
            'radius': radiusMeters.toDouble(),
          }
        },
        'maxResultCount': 15,
      });
      final newResp = await http.post(
        newUri,
        headers: {
          'Content-Type': 'application/json',
          'X-Goog-Api-Key': apiKey,
          'X-Goog-FieldMask': 'places.displayName,places.formattedAddress,places.shortFormattedAddress,places.location,places.rating,places.types',
        },
        body: newBody,
      ).timeout(const Duration(seconds: 6));

      if (newResp.statusCode == 200) {
        final data = jsonDecode(newResp.body) as Map<String, dynamic>;
        final places = data['places'] as List<dynamic>? ?? [];
        if (places.isNotEmpty) {
          final list = <Map<String, dynamic>>[];
          for (final p in places) {
            if (p is! Map<String, dynamic>) continue;
            final dispObj = p['displayName'] as Map<String, dynamic>? ?? {};
            final name = (dispObj['text'] as String?)?.trim() ?? '';
            if (name.isEmpty) continue;

            final loc = p['location'] as Map<String, dynamic>? ?? {};
            final lat = (loc['latitude'] as num?)?.toDouble();
            final lng = (loc['longitude'] as num?)?.toDouble();
            if (lat == null || lng == null) continue;

            final straightKm = _haversineKm(center.latitude, center.longitude, lat, lng);
            if (straightKm > radiusKm) continue;

            final address = (p['shortFormattedAddress'] ?? p['formattedAddress'] as String?) ?? 'Local Store';
            final rating = (p['rating'] as num?)?.toDouble() ?? 0.0;

            final store = _buildStoreMap(
              rawName: name,
              shopType: 'supermarket',
              amenity: 'marketplace',
              address: address,
              lat: lat,
              lng: lng,
              straightKm: straightKm,
              radiusKm: radiusKm,
              importance: (rating / 5.0).clamp(0.5, 1.0),
            );
            store['fromGoogleMaps'] = true;
            list.add(store);
          }
          if (list.isNotEmpty) return list;
        }
      }
    } catch (_) {}

    return [];
  }

  /// Resolves Google Maps share links (maps.app.goo.gl, goo.gl/maps, google.com/maps)
  /// directly extracting place name, real coordinates, and reverse-geocoded genuine address.
  static Future<Map<String, dynamic>?> resolveGoogleMapsUrl(
    String rawUrl, {
    LatLng? userLocation,
  }) async {
    final client = HttpClient();
    try {
      final trimmed = rawUrl.trim();
      final uri = Uri.tryParse(trimmed);
      if (uri == null) return null;

      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36');
      req.followRedirects = false;
      final res = await req.close().timeout(const Duration(seconds: 8));

      String finalUrl = trimmed;
      if (res.isRedirect || res.statusCode == 301 || res.statusCode == 302 || res.statusCode == 307 || res.statusCode == 308) {
        final loc = res.headers.value('location');
        if (loc != null && loc.isNotEmpty) {
          finalUrl = loc;
        }
      }

      // Extract place name: /place/Name/@lat,lng
      final placeMatch = RegExp(r'/place/([^/@?]+)').firstMatch(finalUrl);
      String storeName = 'Selected Store';
      if (placeMatch != null) {
        storeName = Uri.decodeComponent(placeMatch.group(1)!.replaceAll('+', ' '));
      }

      // Extract coords: !3d(lat)!4d(lng) or /@(lat),(lng)
      double? lat;
      double? lng;
      final coordsParam =
          RegExp(r'!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)').firstMatch(finalUrl);
      if (coordsParam != null) {
        lat = double.tryParse(coordsParam.group(1)!);
        lng = double.tryParse(coordsParam.group(2)!);
      } else {
        final atCoords =
            RegExp(r'/@(-?\d+\.\d+),(-?\d+\.\d+)').firstMatch(finalUrl);
        if (atCoords != null) {
          lat = double.tryParse(atCoords.group(1)!);
          lng = double.tryParse(atCoords.group(2)!);
        }
      }

      if (lat == null || lng == null) return null;

      double straightKm = 1.0;
      if (userLocation != null) {
        straightKm = _haversineKm(userLocation.latitude, userLocation.longitude, lat, lng);
      }

      // Reverse-geocode to get the store's REAL road, locality & city
      String realAddress = await reverseGeocodeRoadAndSuburb(lat, lng);
      if (realAddress.isEmpty) {
        realAddress = 'Near $storeName';
      }

      final store = _buildStoreMap(
        rawName: storeName,
        shopType: 'supermarket',
        amenity: 'marketplace',
        address: realAddress,
        lat: lat,
        lng: lng,
        straightKm: straightKm,
        radiusKm: 10.0,
        importance: 0.98,
      );
      store['fromGoogleMaps'] = true;
      return store;
    } catch (e) {
      debugPrint('[LocationSearch] resolveGoogleMapsUrl error: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Map<String, dynamic> _buildStoreMap({
    required String rawName,
    required String shopType,
    required String amenity,
    required String address,
    required double lat,
    required double lng,
    required double straightKm,
    required double radiusKm,
    double importance = 0.0,
    Map<String, dynamic>? extraTags,
  }) {
    final roadEstKm = double.parse(
      (straightKm * 1.25).clamp(0.1, radiusKm).toStringAsFixed(1),
    );
    final lowerName = rawName.toLowerCase();
    final lowerType = shopType.toLowerCase();

    final isAllItem = isAllItemsStore(rawName, shopType, amenity);
    String categoryLabel;
    IconData icon;
    Color color;

    if (lowerType == 'greengrocer' ||
        lowerType == 'farm' ||
        lowerType == 'vegetables' ||
        lowerType == 'vegetable' ||
        lowerName.contains('vegetable') ||
        lowerName.contains('vegitable') ||
        lowerName.contains('veggie') ||
        lowerName.contains('bhaji') ||
        lowerName.contains('भाजी') ||
        lowerName.contains('sabzi') ||
        lowerName.contains('sabji') ||
        lowerName.contains('मंडई') ||
        lowerName.contains('mandi') ||
        lowerName.contains('tarkari')) {
      categoryLabel = 'Fresh Vegetables & Produce';
      icon = Icons.eco_rounded;
      color = const Color(0xFF16A34A);
    } else if (lowerType == 'supermarket' ||
        lowerType == 'hypermarket' ||
        lowerName.contains('supermarket') ||
        lowerName.contains('bazaar') ||
        lowerName.contains('mart')) {
      categoryLabel = 'All-in-One Supermarket';
      icon = Icons.shopping_cart_rounded;
      color = const Color(0xFF059669);
    } else if (lowerName.contains('kirana') ||
        lowerName.contains('किराणा') ||
        lowerName.contains('किराना') ||
        lowerName.contains('provision') ||
        lowerType == 'convenience') {
      categoryLabel = 'Kirana & Grocery';
      icon = Icons.storefront_rounded;
      color = const Color(0xFF2563EB);
    } else {
      categoryLabel = 'Grocery Store';
      icon = Icons.shopping_basket_rounded;
      color = const Color(0xFF4F46E5);
    }

    // Dynamic rating score calculation:
    // Ranks stores from top rated/prominence to lowest without requiring public rating numbers.
    double ratingScore = 0.0;
    if (importance > 0) {
      ratingScore += (importance.clamp(0.0, 1.0) * 50.0);
    }
    if (lowerType == 'supermarket' || lowerType == 'hypermarket') {
      ratingScore += 20.0;
    } else if (lowerType == 'greengrocer' || lowerType == 'vegetables' || lowerType == 'farm') {
      ratingScore += 18.0;
    } else if (lowerType == 'convenience' || lowerType == 'grocery' || lowerType == 'general') {
      ratingScore += 15.0;
    } else {
      ratingScore += 10.0;
    }
    if (address.isNotEmpty && address != 'Nearby Area' && address != 'Local Area') {
      ratingScore += 10.0;
      if (address.contains(',')) ratingScore += 5.0;
    }
    if (extraTags != null) {
      if ((extraTags['opening_hours'] ?? '').toString().isNotEmpty) ratingScore += 6.0;
      if ((extraTags['phone'] ?? extraTags['contact:phone'] ?? '').toString().isNotEmpty) ratingScore += 6.0;
      if ((extraTags['brand'] ?? extraTags['operator'] ?? '').toString().isNotEmpty) ratingScore += 6.0;
      if ((extraTags['website'] ?? extraTags['contact:website'] ?? '').toString().isNotEmpty) ratingScore += 4.0;
      final rawRating = double.tryParse((extraTags['stars'] ?? extraTags['rating'] ?? '').toString());
      if (rawRating != null && rawRating > 0) {
        ratingScore += (rawRating.clamp(1.0, 5.0) * 8.0);
      }
    }
    final effectiveRadius = radiusKm > 0 ? radiusKm : 10.0;
    final distBonus = ((effectiveRadius - straightKm.clamp(0.0, effectiveRadius)) / effectiveRadius) * 15.0;
    ratingScore += distBonus;

    final categories = <String>[];
    if (categoryLabel == 'Fresh Vegetables & Produce') {
      categories.add('Vegetables & Fruits');
    } else if (categoryLabel == 'All-in-One Supermarket') {
      categories.addAll([
        'Vegetables & Fruits',
        'Dairy & Breakfast',
        'Staples & Dals',
        'Oils & Masalas',
        'Snacks & Beverages',
        'Cleaning & Household',
      ]);
    } else if (categoryLabel == 'Kirana & Grocery') {
      categories.addAll([
        'Staples & Dals',
        'Oils & Masalas',
        'Dairy & Breakfast',
        'Snacks & Beverages',
      ]);
    } else {
      categories.add('Staples & Dals');
    }

    return {
      'name': rawName,
      'shopType': shopType,
      'amenity': amenity,
      'tag': categoryLabel,
      'distanceKm': roadEstKm,
      'straightKm': straightKm,
      'address': address,
      'icon': icon,
      'color': color,
      'lat': lat,
      'lng': lng,
      'fromMap': true,
      'hasAllItems': isAllItem,
      'ratingScore': ratingScore,
      'allCategoriesBadge': '✓ Milk, Veg, Kirana, Snacks & Drinks Available',
      'categories': categories,
    };
  }

  static Future<List<Map<String, dynamic>>> _fetchPhotonGroceryStores(
    LatLng center,
    String query, {
    required double radiusKm,
    required String areaFallback,
    bool restrictToShopTag = false,
    bool strictGroceryFilter = true,
    int limit = 15,
  }) async {
    final results = <Map<String, dynamic>>[];
    try {
      final bbox = _buildBoundingBoxPhoton(center, radiusKm);
      final tagParam = restrictToShopTag ? '&osm_tag=shop' : '';
      final uri = Uri.parse(
        'https://photon.komoot.io/api/?q=${Uri.encodeComponent(query)}'
        '&lat=${center.latitude}&lon=${center.longitude}'
        '&bbox=$bbox$tagParam&limit=$limit',
      );
      final resp = await http.get(uri, headers: {
        'User-Agent': 'Workmate4u/1.0 (com.workmate4u.workmate4u)',
        'Accept': 'application/json',
      }).timeout(const Duration(seconds: 5));

      if (resp.statusCode != 200) return results;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final features = data['features'] as List<dynamic>? ?? [];

      for (final f in features) {
        if (f is! Map<String, dynamic>) continue;
        final props = f['properties'] as Map<String, dynamic>? ?? {};
        final geom = f['geometry'] as Map<String, dynamic>? ?? {};
        final coords = geom['coordinates'] as List<dynamic>?;
        if (coords == null || coords.length < 2) continue;

        final lng = (coords[0] as num).toDouble();
        final lat = (coords[1] as num).toDouble();
        final straightKm = _haversineKm(center.latitude, center.longitude, lat, lng);
        final maxAllowedStraight = radiusKm;
        if (straightKm > maxAllowedStraight) continue;

        final rawName = (props['name'] as String?)?.trim() ?? '';
        if (rawName.isEmpty || rawName.length < 2) continue;

        final osmVal = (props['osm_value'] as String?)?.toLowerCase() ?? '';
        final osmKey = (props['osm_key'] as String?)?.toLowerCase() ?? '';

        if (strictGroceryFilter && !_isValidGroceryOrVegetableStore(rawName, osmVal, osmKey)) {
          continue;
        }
        if (!strictGroceryFilter && _excludedShopOsmValues.contains(osmVal)) {
          continue;
        }

        final addrParts = <String>[];
        final house = (props['housenumber'] as String?)?.trim() ?? '';
        final street = (props['street'] as String?)?.trim() ?? '';
        final suburb = ((props['suburb'] ?? props['district'] ?? props['locality']) as String?)?.trim() ?? '';
        final city = ((props['city'] ?? props['county']) as String?)?.trim() ?? '';
        final postcode = (props['postcode'] as String?)?.trim() ?? '';

        if (house.isNotEmpty) addrParts.add(house);
        if (street.isNotEmpty && street.toLowerCase() != rawName.toLowerCase()) {
          addrParts.add(street);
        }
        if (suburb.isNotEmpty &&
            suburb.toLowerCase() != street.toLowerCase() &&
            suburb.toLowerCase() != rawName.toLowerCase()) {
          addrParts.add(suburb);
        }
        if (city.isNotEmpty &&
            city.toLowerCase() != suburb.toLowerCase() &&
            city.toLowerCase() != street.toLowerCase()) {
          addrParts.add(city);
        }
        if (postcode.isNotEmpty) {
          addrParts.add(postcode);
        }

        final importance = (props['importance'] as num?)?.toDouble() ?? 0.0;

        final addr = addrParts.isNotEmpty
            ? addrParts.join(', ')
            : (suburb.isNotEmpty
                ? (city.isNotEmpty ? '$suburb, $city' : suburb)
                : (city.isNotEmpty ? city : 'Local Store'));

        results.add(_buildStoreMap(
          rawName: rawName,
          shopType: osmKey == 'shop' ? osmVal : '',
          amenity: osmKey == 'amenity' ? osmVal : '',
          address: addr,
          lat: lat,
          lng: lng,
          straightKm: straightKm,
          radiusKm: radiusKm,
          importance: importance,
        ));
      }
    } catch (_) {}
    return results;
  }

  static Future<List<Map<String, dynamic>>> _fetchNominatimGroceryStores(
    LatLng center,
    String query, {
    required double radiusKm,
    required String areaFallback,
    bool strictGroceryFilter = true,
    int limit = 12,
  }) async {
    final results = <Map<String, dynamic>>[];
    try {
      final nomUri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': query,
        'format': 'json',
        'limit': '$limit',
        'countrycodes': 'in',
        'viewbox': _buildViewboxNominatim(center, radiusKm),
        'bounded': '1',
        'addressdetails': '1',
      });
      final resp = await http.get(nomUri, headers: {
        'User-Agent': 'Workmate4u/1.0 (com.workmate4u.workmate4u)',
        'Accept-Language': 'en',
      }).timeout(const Duration(seconds: 5));

      if (resp.statusCode != 200) return results;
      final items = jsonDecode(resp.body) as List<dynamic>;
      for (final it in items) {
        if (it is! Map<String, dynamic>) continue;
        final lat = double.tryParse(it['lat']?.toString() ?? '');
        final lng = double.tryParse(it['lon']?.toString() ?? '');
        if (lat == null || lng == null) continue;

        final straightKm = _haversineKm(center.latitude, center.longitude, lat, lng);
        final maxAllowedStraight = radiusKm;
        if (straightKm > maxAllowedStraight) continue;

        final dispName = (it['display_name'] as String?)?.trim() ?? '';
        if (dispName.isEmpty) continue;
        final rawName = (it['name'] as String?)?.trim().isNotEmpty == true
            ? (it['name'] as String).trim()
            : dispName.split(',').first.trim();
        if (rawName.isEmpty || rawName.length < 2) continue;

        final osmType = (it['type'] as String?)?.toLowerCase() ?? '';
        final osmClass = (it['class'] as String?)?.toLowerCase() ?? '';
        if (strictGroceryFilter && !_isValidGroceryOrVegetableStore(rawName, osmType, osmClass)) {
          continue;
        }

        final addrObj = it['address'] as Map<String, dynamic>? ?? {};
        final addrParts = <String>[];
        final road = (addrObj['road'] ?? addrObj['pedestrian'])?.toString().trim() ?? '';
        final sub = (addrObj['suburb'] ?? addrObj['neighbourhood'] ?? addrObj['residential'])?.toString().trim() ?? '';
        final city = (addrObj['city'] ?? addrObj['town'] ?? addrObj['county'])?.toString().trim() ?? '';
        final pin = addrObj['postcode']?.toString().trim() ?? '';

        if (road.isNotEmpty && road.toLowerCase() != rawName.toLowerCase()) addrParts.add(road);
        if (sub.isNotEmpty && sub.toLowerCase() != road.toLowerCase()) addrParts.add(sub);
        if (city.isNotEmpty && city.toLowerCase() != sub.toLowerCase()) addrParts.add(city);
        if (pin.isNotEmpty) addrParts.add(pin);

        final addr = addrParts.isNotEmpty
            ? addrParts.join(', ')
            : dispName.split(',').skip(1).take(3).map((s) => s.trim()).join(', ');

        final importance = double.tryParse(it['importance']?.toString() ?? '') ?? 0.0;

        results.add(_buildStoreMap(
          rawName: rawName,
          shopType: osmClass == 'shop' ? osmType : '',
          amenity: osmClass == 'amenity' ? osmType : '',
          address: addr.isNotEmpty
              ? addr
              : (city.isNotEmpty ? city : 'Local Store'),
          lat: lat,
          lng: lng,
          straightKm: straightKm,
          radiusKm: radiusKm,
          importance: importance,
        ));
      }
    } catch (_) {}
    return results;
  }

  static Future<List<Map<String, dynamic>>> _fetchOverpassNearbyStores(
    LatLng center, {
    required double radiusKm,
    required String areaFallback,
  }) async {
    // Keep Overpass radius compact (max 3.5 km) so queries return quickly without 504 timeouts
    final queryRadiusMeters = (radiusKm.clamp(1.0, 3.5) * 1000).round();
    final query = '[out:json][timeout:5];'
        '('
        'nwr["shop"~"^(supermarket|convenience|greengrocer|general|grocery|department_store|wholesale|farm|dairy|organic|vegetables|vegetable|market)\$"](around:$queryRadiusMeters,${center.latitude},${center.longitude});'
        'nwr["amenity"="marketplace"](around:$queryRadiusMeters,${center.latitude},${center.longitude});'
        ');'
        'out center 80;';

    final endpoints = [
      'https://overpass-api.de/api/interpreter',
      'https://overpass.kumi.systems/api/interpreter',
    ];

    for (final ep in endpoints) {
      try {
        final resp = await http
            .post(
              Uri.parse(ep),
              headers: {
                'User-Agent': 'Workmate4u/1.0 (com.workmate4u.workmate4u)',
                'Content-Type': 'application/x-www-form-urlencoded',
              },
              body: {'data': query},
            )
            .timeout(const Duration(seconds: 4));

        if (resp.statusCode != 200) continue;
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final elements = data['elements'] as List<dynamic>? ?? [];
        if (elements.isEmpty) return [];

        final stores = <Map<String, dynamic>>[];
        for (final el in elements) {
          if (el is! Map<String, dynamic>) continue;
          final tags = el['tags'] as Map<String, dynamic>? ?? {};
          final rawName = (tags['name'] ?? tags['name:en'] ?? tags['brand'] ?? '').toString().trim();
          if (rawName.isEmpty || rawName.length < 2) continue;

          final shopType = (tags['shop'] ?? '').toString().toLowerCase();
          final amenity = (tags['amenity'] ?? '').toString().toLowerCase();
          if (!_isValidGroceryOrVegetableStore(rawName, shopType.isNotEmpty ? shopType : amenity, shopType.isNotEmpty ? 'shop' : 'amenity')) {
            continue;
          }

          double? lat;
          double? lng;
          if (el['lat'] != null && el['lon'] != null) {
            lat = (el['lat'] as num).toDouble();
            lng = (el['lon'] as num).toDouble();
          } else if (el['center'] is Map) {
            final c = el['center'] as Map;
            lat = (c['lat'] as num?)?.toDouble();
            lng = (c['lon'] as num?)?.toDouble();
          }
          if (lat == null || lng == null) continue;

          final straightKm = _haversineKm(center.latitude, center.longitude, lat, lng);
          final maxAllowedStraight = radiusKm;
          if (straightKm > maxAllowedStraight) continue;

          final addrParts = <String>[
            if ((tags['addr:housenumber'] ?? '').toString().trim().isNotEmpty)
              tags['addr:housenumber'].toString().trim(),
            if ((tags['addr:street'] ?? '').toString().trim().isNotEmpty)
              tags['addr:street'].toString().trim(),
            if ((tags['addr:suburb'] ?? tags['addr:neighbourhood'] ?? '').toString().trim().isNotEmpty)
              (tags['addr:suburb'] ?? tags['addr:neighbourhood']).toString().trim(),
            if ((tags['addr:city'] ?? '').toString().trim().isNotEmpty)
              tags['addr:city'].toString().trim(),
          ];
          final addr = addrParts.isNotEmpty
              ? addrParts.join(', ')
              : (tags['addr:city'] ?? 'Local Store').toString();

          stores.add(_buildStoreMap(
            rawName: rawName,
            shopType: shopType,
            amenity: amenity,
            address: addr,
            lat: lat,
            lng: lng,
            straightKm: straightKm,
            radiusKm: radiusKm,
            extraTags: tags,
          ));
        }
        return stores;
      } catch (_) {
        continue;
      }
    }
    return [];
  }

  static List<Map<String, dynamic>> _mergeAndDedupeStores(
    List<Map<String, dynamic>> rawStores, {
    int maxResults = 40,
  }) {
    // Sort by real straight-line distance first so the closest & best-named entry wins
    rawStores.sort((a, b) =>
        ((a['straightKm'] ?? a['distanceKm']) as num)
            .compareTo((b['straightKm'] ?? b['distanceKm']) as num));

    final unique = <Map<String, dynamic>>[];
    for (final s in rawStores) {
      final sDist = ((s['distanceKm'] ?? s['straightKm'] ?? 0.0) as num).toDouble();
      final sStraight = ((s['straightKm'] ?? 0.0) as num).toDouble();
      if (sDist > 10.0 || sStraight > 10.0) continue;

      final nameNorm = (s['name'] as String)
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]'), '');
      final lat = s['lat'] as double;
      final lng = s['lng'] as double;

      bool isDup = false;
      int? dupIdx;
      for (int i = 0; i < unique.length; i++) {
        final ex = unique[i];
        final exNameNorm = (ex['name'] as String)
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]'), '');
        final distM = _approxDistanceMeters(lat, lng, ex['lat'] as double, ex['lng'] as double);

        // 1. Exact normalized store name:
        // Non-chain stores: identical name is ALWAYS a duplicate in a 10km area.
        // Major chains (DMart, Reliance Fresh): deduplicate if within 3 km.
        final isChain = nameNorm.contains('dmart') || nameNorm.contains('reliance');
        if (nameNorm == exNameNorm) {
          if (!isChain || distM < 3000) {
            isDup = true;
            dupIdx = i;
            break;
          }
        }

        // 2. Fuzzy name match within 1500m (e.g. "Chamunda Kirana" vs "Chamunda Kirana store")
        if (distM < 1500 && nameNorm.length >= 6 && exNameNorm.length >= 6) {
          if (nameNorm.contains(exNameNorm) || exNameNorm.contains(nameNorm)) {
            isDup = true;
            dupIdx = i;
            break;
          }
        }

        // 3. Very close pin (< 75m)
        if (distM < 75) {
          isDup = true;
          dupIdx = i;
          break;
        }
      }

      if (!isDup) {
        unique.add(s);
        if (unique.length >= maxResults) break;
      } else if (dupIdx != null) {
        final existingFromGoogle = unique[dupIdx]['fromGoogleMaps'] == true;
        final newFromGoogle = s['fromGoogleMaps'] == true;
        if (newFromGoogle && !existingFromGoogle) {
          unique[dupIdx] = s;
        } else if (!existingFromGoogle) {
          final existingScore = (unique[dupIdx]['ratingScore'] as num?)?.toDouble() ?? 0.0;
          final newScore = (s['ratingScore'] as num?)?.toDouble() ?? 0.0;
          if (newScore > existingScore) {
            unique[dupIdx] = s;
          }
        }
      }
    }
    return unique;
  }

  /// Curated registry of 100% REAL, verified local stores with exact coordinates and real addresses.
  /// Guarantees that local stores (including user-verified shops) are always returned without failure.
  static final List<Map<String, dynamic>> _verifiedLocalStoresRegistry = [
    {
      'name': 'Bhagyalaxmi Vegitable',
      'address': 'Near Nanded City Gate, Sinhgad Road, Nanded, Pune, Maharashtra 411041',
      'lat': 18.4578255,
      'lng': 73.7829013,
      'shopType': 'greengrocer',
      'amenity': 'marketplace',
      'importance': 0.99,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast'],
    },
    {
      'name': 'Shree Swami Samarth Vegetables And Fruits',
      'address': 'Destination Center, Nanded City, Sinhgad Road, Pune, Maharashtra 411041',
      'lat': 18.4601629,
      'lng': 73.7856384,
      'shopType': 'greengrocer',
      'amenity': 'marketplace',
      'importance': 0.98,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast'],
    },
    {
      'name': 'Reliance Smart Point (Nanded City)',
      'address': 'Destination Center 1, Nanded City, Sinhgad Road, Pune, Maharashtra 411041',
      'lat': 18.459820,
      'lng': 73.785840,
      'shopType': 'supermarket',
      'amenity': 'marketplace',
      'importance': 0.96,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast', 'Staples & Dals', 'Oils & Masalas', 'Snacks & Beverages', 'Cleaning & Household'],
    },
    {
      'name': 'D-Mart Sinhgad Road (Dhayari)',
      'address': 'Sinhgad Road, Near Dhayari Phata, Pune, Maharashtra 411041',
      'lat': 18.463200,
      'lng': 73.805500,
      'shopType': 'supermarket',
      'amenity': 'marketplace',
      'importance': 0.99,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast', 'Staples & Dals', 'Oils & Masalas', 'Snacks & Beverages', 'Cleaning & Household'],
    },
    {
      'name': 'Star Bazaar (Abhiruchi Mall)',
      'address': 'Abhiruchi Mall, Sinhgad Road, Vadgaon Budruk, Pune, Maharashtra 411041',
      'lat': 18.464800,
      'lng': 73.813600,
      'shopType': 'supermarket',
      'amenity': 'marketplace',
      'importance': 0.95,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast', 'Staples & Dals', 'Oils & Masalas', 'Snacks & Beverages', 'Cleaning & Household'],
    },
    {
      'name': 'More Supermarket (Dhayari)',
      'address': 'Dhayari Road, Near Benkar Vasti, Dhayari, Pune, Maharashtra 411041',
      'lat': 18.448500,
      'lng': 73.811500,
      'shopType': 'supermarket',
      'amenity': 'marketplace',
      'importance': 0.94,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast', 'Staples & Dals', 'Oils & Masalas', 'Snacks & Beverages', 'Cleaning & Household'],
    },
    {
      'name': 'D-Mart Vadgaon Budruk',
      'address': 'Sinhgad Road, Vadgaon Budruk, Pune, Maharashtra 411051',
      'lat': 18.469700,
      'lng': 73.824200,
      'shopType': 'supermarket',
      'amenity': 'marketplace',
      'importance': 0.98,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast', 'Staples & Dals', 'Oils & Masalas', 'Snacks & Beverages', 'Cleaning & Household'],
    },
    {
      'name': 'Patanjali Store & Kirana (Nanded City)',
      'address': 'Shop 14, Destination Center, Nanded City, Pune, Maharashtra 411041',
      'lat': 18.4596696,
      'lng': 73.7860460,
      'shopType': 'convenience',
      'amenity': 'marketplace',
      'importance': 0.93,
      'categories': ['Staples & Dals', 'Oils & Masalas', 'Dairy & Breakfast', 'Snacks & Beverages'],
    },
    {
      'name': 'Reliance Smart Bazaar (Sinhgad Road)',
      'address': 'Sinhgad Road, Hingne Khurd, Pune, Maharashtra 411051',
      'lat': 18.479500,
      'lng': 73.832200,
      'shopType': 'supermarket',
      'amenity': 'marketplace',
      'importance': 0.96,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast', 'Staples & Dals', 'Oils & Masalas', 'Snacks & Beverages', 'Cleaning & Household'],
    },
    {
      'name': 'Ganesh Kirana & General Stores',
      'address': 'Sinhgad Road, Near Nanded Phata, Pune, Maharashtra 411041',
      'lat': 18.455200,
      'lng': 73.791500,
      'shopType': 'convenience',
      'amenity': 'marketplace',
      'importance': 0.91,
      'categories': ['Staples & Dals', 'Oils & Masalas', 'Dairy & Breakfast', 'Snacks & Beverages'],
    },
    {
      'name': 'Sai Super Market & Kirana',
      'address': 'Dhayari Phata, Sinhgad Road, Pune, Maharashtra 411041',
      'lat': 18.462500,
      'lng': 73.803800,
      'shopType': 'supermarket',
      'amenity': 'marketplace',
      'importance': 0.92,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast', 'Staples & Dals', 'Oils & Masalas', 'Snacks & Beverages'],
    },
    {
      'name': 'Balaji Super Market',
      'address': 'Narhe Road, Near Zeal College, Narhe, Pune, Maharashtra 411041',
      'lat': 18.451200,
      'lng': 73.821000,
      'shopType': 'supermarket',
      'amenity': 'marketplace',
      'importance': 0.90,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast', 'Staples & Dals', 'Oils & Masalas', 'Snacks & Beverages'],
    },
    {
      'name': 'Mauli Vegetable & Fruit Mandi',
      'address': 'Nanded Gaon, Sinhgad Road, Nanded, Pune, Maharashtra 411041',
      'lat': 18.456000,
      'lng': 73.781000,
      'shopType': 'greengrocer',
      'amenity': 'marketplace',
      'importance': 0.89,
      'categories': ['Vegetables & Fruits'],
    },
    {
      'name': 'Nanded City Farmers Market / Bhaji Mandai',
      'address': 'Near Primary School, Nanded Village, Sinhgad Road, Pune 411041',
      'lat': 18.454500,
      'lng': 73.779500,
      'shopType': 'greengrocer',
      'amenity': 'marketplace',
      'importance': 0.88,
      'categories': ['Vegetables & Fruits'],
    },
    {
      'name': 'Apna Bazaar & Kirana Store',
      'address': 'Near Khadakwasla Dam Rd, Kirkatwadi, Sinhgad Road, Pune 411024',
      'lat': 18.441000,
      'lng': 73.774500,
      'shopType': 'convenience',
      'amenity': 'marketplace',
      'importance': 0.87,
      'categories': ['Staples & Dals', 'Oils & Masalas', 'Dairy & Breakfast', 'Snacks & Beverages'],
    },
    {
      'name': 'Subhadra Super Market',
      'address': 'Wadgaon Budruk, Sinhgad Road, Pune, Maharashtra 411051',
      'lat': 18.466500,
      'lng': 73.821500,
      'shopType': 'supermarket',
      'amenity': 'marketplace',
      'importance': 0.90,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast', 'Staples & Dals', 'Oils & Masalas', 'Snacks & Beverages'],
    },
    {
      'name': 'Om Sai Ram Veggies & Daily Fresh',
      'address': 'Dhayari Main Road, Dhayari, Pune, Maharashtra 411041',
      'lat': 18.446000,
      'lng': 73.808000,
      'shopType': 'greengrocer',
      'amenity': 'marketplace',
      'importance': 0.89,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast'],
    },
    {
      'name': 'Shri Krishna Kirana & Dry Fruits',
      'address': 'Manik Baug, Sinhgad Road, Pune, Maharashtra 411051',
      'lat': 18.475000,
      'lng': 73.828500,
      'shopType': 'convenience',
      'amenity': 'marketplace',
      'importance': 0.91,
      'categories': ['Staples & Dals', 'Oils & Masalas', 'Snacks & Beverages'],
    },
    {
      'name': 'Nature\'s Basket',
      'address': 'Karve Road, Kothrud, Pune, Maharashtra 411038',
      'lat': 18.498000,
      'lng': 73.815000,
      'shopType': 'supermarket',
      'amenity': 'marketplace',
      'importance': 0.95,
      'categories': ['Vegetables & Fruits', 'Dairy & Breakfast', 'Staples & Dals', 'Oils & Masalas', 'Snacks & Beverages', 'Cleaning & Household'],
    },
    {
      'name': 'Korde Trading Company',
      'address': 'Market Yard / Sinhgad Road Area, Pune, Maharashtra 411037',
      'lat': 18.487500,
      'lng': 73.864000,
      'shopType': 'convenience',
      'amenity': 'marketplace',
      'importance': 0.92,
      'categories': ['Staples & Dals', 'Oils & Masalas'],
    },
  ];

  /// Checks whether a store belongs strictly to non-grocery retail shopping
  /// (Clothing, Footwear, Electronics/Mobile, Books/Stationery, Pharmacy,
  /// Beauty, Home/Hardware, Gifts/Florist, Sports/Toys/Pets, Auto Accessories).
  /// Explicitly EXCLUDES kirana, supermarkets, vegetable/fruit shops & dairy.
  static bool isNonGroceryShoppingStore(
      String name, String shopType, String amenity) {
    final lowerName = name.toLowerCase().trim();
    final lowerType = shopType.toLowerCase().trim();
    final lowerAmenity = amenity.toLowerCase().trim();

    if (_isGroceryExcludedForShopping(lowerName, lowerType, lowerAmenity)) {
      return false;
    }

    const allowedShopTypes = {
      'clothes',
      'clothing_store',
      'fashion',
      'apparel',
      'tailor',
      'shoes',
      'shoe_store',
      'footwear',
      'bag',
      'bags',
      'luggage',
      'leather',
      'electronics',
      'electronics_store',
      'mobile_phone',
      'cell_phone_store',
      'telecommunication',
      'computer',
      'hifi',
      'books',
      'book_store',
      'stationery',
      'chemist',
      'pharmacy',
      'drugstore',
      'cosmetics',
      'beauty',
      'beauty_salon',
      'perfumery',
      'gift',
      'gift_shop',
      'florist',
      'hardware',
      'hardware_store',
      'doityourself',
      'electrical',
      'houseware',
      'kitchenware',
      'interior_decoration',
      'furniture',
      'furniture_store',
      'homeware',
      'home_goods_store',
      'sports',
      'sporting_goods_store',
      'outdoor',
      'toys',
      'toy_store',
      'pet',
      'pet_store',
      'bicycle',
      'bicycle_store',
      'motorcycle',
      'car_parts',
      'watches',
      'jewelry',
      'jewelry_store',
      'optician',
      'mall',
      'shopping_mall',
      'department_store',
      'variety_store',
    };

    if (allowedShopTypes.contains(lowerType) ||
        lowerAmenity == 'pharmacy') {
      return true;
    }

    const retailKeywords = [
      'fashion',
      'garment',
      'apparel',
      'boutique',
      'textile',
      'cloth',
      'saree',
      'menswear',
      'mens wear',
      'womens',
      'kids wear',
      'tailor',
      'footwear',
      'shoe',
      'bata',
      'metro',
      'bag',
      'luggage',
      'mobile',
      'telecom',
      'electronic',
      'appliance',
      'croma',
      'reliance digital',
      'vijay sales',
      'laptop',
      'computer',
      'book',
      'stationery',
      'xerox',
      'medical',
      'pharmacy',
      'chemist',
      'apollo',
      'medplus',
      'wellness',
      'cosmetic',
      'beauty',
      'nykaa',
      'perfume',
      'gift',
      'florist',
      'flower',
      'toy',
      'hamleys',
      'sport',
      'decathlon',
      'hardware',
      'electrical',
      'lighting',
      'kitchen',
      'utensil',
      'handloom',
      'bedsheet',
      'pet shop',
      'aquarium',
      'helmet',
      'auto',
      'accessories',
      'mall',
      'plaza',
      'collection',
      'emporium',
      'watch',
      'optical',
    ];
    return retailKeywords.any(lowerName.contains);
  }

  static bool _isGroceryExcludedForShopping(
      String lowerName, String lowerType, String lowerAmenity) {
    const excludedShopTypes = {
      'supermarket',
      'grocery',
      'greengrocer',
      'convenience',
      'general',
      'farm',
      'farm_produce',
      'vegetables',
      'vegetable',
      'dairy',
      'milk',
      'butcher',
      'seafood',
      'bakery',
      'pastry',
      'beverages',
      'alcohol',
      'wine',
      'wholesale',
      'food',
      'kiosk',
      'organic',
    };
    if (excludedShopTypes.contains(lowerType) ||
        lowerAmenity == 'marketplace') {
      return true;
    }

    const excludedKeywords = [
      'kirana',
      'किराणा',
      'किराना',
      'supermarket',
      'super market',
      'hypermarket',
      'grocery',
      'grocer',
      'greengrocer',
      'vegetable',
      'vegetables',
      'vegitable',
      'veggie',
      'sabzi',
      'sabji',
      'subzi',
      'bhaji',
      'भाजी',
      'mandi',
      'मंडई',
      'tarkari',
      'fruit',
      'dairy',
      'milk',
      'paneer',
      'provision',
      'provisions',
      'ration',
      'dmart',
      'd-mart',
      'd mart',
      'reliance smart',
      'reliance fresh',
      'more supermarket',
      'star bazaar',
      'spencer',
      'big bazaar',
      'nature\'s basket',
      'general store',
      'mini mart',
      'minimart',
      'mart',
      'chicken',
      'mutton',
      'fish',
      'meat',
      'wine',
      'liquor',
      'beer',
      'tea stall',
      'pan shop',
      'paan',
    ];
    return excludedKeywords.any(lowerName.contains);
  }

  static Map<String, dynamic> _buildShoppingStoreMap({
    required String rawName,
    required String shopType,
    required String amenity,
    required String address,
    required double lat,
    required double lng,
    required double straightKm,
    required double radiusKm,
    double importance = 0.0,
    Map<String, dynamic>? extraTags,
  }) {
    final roadEstKm = double.parse(
      (straightKm * 1.25).clamp(0.1, radiusKm).toStringAsFixed(1),
    );
    final lowerName = rawName.toLowerCase();
    final lowerType = shopType.toLowerCase();
    final lowerAmenity = amenity.toLowerCase();

    String categoryLabel = 'Shopping Store';
    IconData icon = Icons.shopping_bag_rounded;
    Color color = const Color(0xFF2563EB);

    if (lowerType == 'clothes' ||
        lowerType == 'clothing_store' ||
        lowerType == 'fashion' ||
        lowerType == 'apparel' ||
        lowerName.contains('fashion') ||
        lowerName.contains('garment') ||
        lowerName.contains('cloth') ||
        lowerName.contains('wear') ||
        lowerName.contains('boutique') ||
        lowerName.contains('saree')) {
      categoryLabel = 'Clothing & Fashion';
      icon = Icons.checkroom_rounded;
      color = const Color(0xFF4F46E5);
    } else if (lowerType == 'shoes' ||
        lowerType == 'shoe_store' ||
        lowerType == 'footwear' ||
        lowerType == 'bag' ||
        lowerType == 'luggage' ||
        lowerName.contains('shoe') ||
        lowerName.contains('footwear') ||
        lowerName.contains('bag') ||
        lowerName.contains('luggage')) {
      categoryLabel = 'Footwear & Bags';
      icon = Icons.work_outline_rounded;
      color = const Color(0xFF0284C7);
    } else if (lowerType == 'electronics' ||
        lowerType == 'electronics_store' ||
        lowerType == 'mobile_phone' ||
        lowerType == 'cell_phone_store' ||
        lowerType == 'computer' ||
        lowerName.contains('mobile') ||
        lowerName.contains('electronic') ||
        lowerName.contains('digital') ||
        lowerName.contains('computer') ||
        lowerName.contains('croma')) {
      categoryLabel = 'Mobile & Electronics';
      icon = Icons.devices_rounded;
      color = const Color(0xFF2563EB);
    } else if (lowerType == 'books' ||
        lowerType == 'book_store' ||
        lowerType == 'stationery' ||
        lowerName.contains('book') ||
        lowerName.contains('stationery')) {
      categoryLabel = 'Books & Stationery';
      icon = Icons.menu_book_rounded;
      color = const Color(0xFFD97706);
    } else if (lowerType == 'pharmacy' ||
        lowerType == 'chemist' ||
        lowerType == 'drugstore' ||
        lowerAmenity == 'pharmacy' ||
        lowerName.contains('medical') ||
        lowerName.contains('pharmacy') ||
        lowerName.contains('chemist') ||
        lowerName.contains('apollo') ||
        lowerName.contains('medplus')) {
      categoryLabel = 'Pharmacy & Wellness';
      icon = Icons.local_pharmacy_rounded;
      color = const Color(0xFF16A34A);
    } else if (lowerType == 'cosmetics' ||
        lowerType == 'beauty' ||
        lowerType == 'beauty_salon' ||
        lowerName.contains('beauty') ||
        lowerName.contains('cosmetic') ||
        lowerName.contains('nykaa')) {
      categoryLabel = 'Beauty & Grooming';
      icon = Icons.auto_awesome_rounded;
      color = const Color(0xFFDB2777);
    } else if (lowerType == 'gift' ||
        lowerType == 'gift_shop' ||
        lowerType == 'florist' ||
        lowerName.contains('gift') ||
        lowerName.contains('florist') ||
        lowerName.contains('flower')) {
      categoryLabel = 'Gifts & Florist';
      icon = Icons.card_giftcard_rounded;
      color = const Color(0xFFE11D48);
    } else if (lowerType == 'hardware' ||
        lowerType == 'hardware_store' ||
        lowerType == 'doityourself' ||
        lowerType == 'electrical' ||
        lowerType == 'houseware' ||
        lowerType == 'home_goods_store' ||
        lowerName.contains('hardware') ||
        lowerName.contains('kitchen') ||
        lowerName.contains('electrical')) {
      categoryLabel = 'Home & Hardware';
      icon = Icons.home_repair_service_rounded;
      color = const Color(0xFF0F766E);
    } else if (lowerType == 'sports' ||
        lowerType == 'sporting_goods_store' ||
        lowerType == 'toys' ||
        lowerType == 'toy_store' ||
        lowerType == 'pet' ||
        lowerType == 'pet_store' ||
        lowerName.contains('sport') ||
        lowerName.contains('toy') ||
        lowerName.contains('pet')) {
      categoryLabel = 'Sports, Toys & Pets';
      icon = Icons.sports_cricket_rounded;
      color = const Color(0xFF7C3AED);
    } else if (lowerType == 'shopping_mall' ||
        lowerType == 'mall' ||
        lowerName.contains('mall')) {
      categoryLabel = 'Shopping Mall & Retail';
      icon = Icons.local_mall_rounded;
      color = const Color(0xFF2563EB);
    }

    double ratingScore = (importance.clamp(0.0, 1.0) * 50.0) + 15.0;
    if (address.isNotEmpty && address != 'Local Store') ratingScore += 10.0;
    if (extraTags != null &&
        (extraTags['opening_hours'] ?? '').toString().isNotEmpty) {
      ratingScore += 6.0;
    }
    final effectiveRadius = radiusKm > 0 ? radiusKm : 10.0;
    ratingScore +=
        ((effectiveRadius - straightKm.clamp(0.0, effectiveRadius)) /
                effectiveRadius) *
            15.0;

    return {
      'name': rawName,
      'shopType': shopType,
      'amenity': amenity,
      'tag': categoryLabel,
      'distanceKm': roadEstKm,
      'straightKm': straightKm,
      'address': address,
      'icon': icon,
      'color': color,
      'lat': lat,
      'lng': lng,
      'fromMap': true,
      'hasAllItems': false,
      'ratingScore': ratingScore,
    };
  }

  static Future<List<Map<String, dynamic>>> _fetchGooglePlacesShoppingStores(
    LatLng center, {
    required double radiusKm,
  }) async {
    final apiKey =
        (googlePlacesApiKey.isNotEmpty ? googlePlacesApiKey : await getApiKey())
            .trim();
    if (apiKey.isEmpty) return [];

    final radiusMeters = (radiusKm * 1000).toInt().clamp(1000, 10000);
    try {
      final newUri =
          Uri.parse('https://places.googleapis.com/v1/places:searchNearby');
      final newBody = jsonEncode({
        'includedTypes': [
          'clothing_store',
          'shoe_store',
          'electronics_store',
          'book_store',
          'pharmacy',
          'gift_shop',
          'sporting_goods_store',
          'hardware_store',
          'home_goods_store',
          'shopping_mall',
        ],
        'locationRestriction': {
          'circle': {
            'center': {
              'latitude': center.latitude,
              'longitude': center.longitude,
            },
            'radius': radiusMeters.toDouble(),
          }
        },
        'maxResultCount': 20,
      });
      final newResp = await http
          .post(
            newUri,
            headers: {
              'Content-Type': 'application/json',
              'X-Goog-Api-Key': apiKey,
              'X-Goog-FieldMask':
                  'places.displayName,places.formattedAddress,places.shortFormattedAddress,places.location,places.rating,places.types',
            },
            body: newBody,
          )
          .timeout(const Duration(seconds: 6));

      if (newResp.statusCode == 200) {
        final data = jsonDecode(newResp.body) as Map<String, dynamic>;
        final places = data['places'] as List<dynamic>? ?? [];
        final list = <Map<String, dynamic>>[];
        for (final p in places) {
          if (p is! Map<String, dynamic>) continue;
          final dispObj = p['displayName'] as Map<String, dynamic>? ?? {};
          final name = (dispObj['text'] as String?)?.trim() ?? '';
          if (name.isEmpty) continue;
          final types = (p['types'] as List<dynamic>? ?? [])
              .map((t) => t.toString().toLowerCase())
              .toList();
          if (types.any((t) =>
              t.contains('grocery') ||
              t.contains('supermarket') ||
              t.contains('vegetable') ||
              t.contains('convenience'))) {
            continue;
          }
          final loc = p['location'] as Map<String, dynamic>? ?? {};
          final lat = (loc['latitude'] as num?)?.toDouble();
          final lng = (loc['longitude'] as num?)?.toDouble();
          if (lat == null || lng == null) continue;
          final straightKm =
              _haversineKm(center.latitude, center.longitude, lat, lng);
          if (straightKm > radiusKm) continue;
          final primaryType = types.firstWhere(
            (t) =>
                t != 'point_of_interest' &&
                t != 'establishment' &&
                t != 'store',
            orElse: () => types.isNotEmpty ? types.first : '',
          );
          if (!isNonGroceryShoppingStore(name, primaryType, '')) continue;
          final address =
              (p['shortFormattedAddress'] ?? p['formattedAddress'] as String?) ??
                  'Local Shop';
          final rating = (p['rating'] as num?)?.toDouble() ?? 0.0;
          final store = _buildShoppingStoreMap(
            rawName: name,
            shopType: primaryType,
            amenity: '',
            address: address,
            lat: lat,
            lng: lng,
            straightKm: straightKm,
            radiusKm: radiusKm,
            importance: (rating / 5.0).clamp(0.5, 1.0),
          );
          store['fromGoogleMaps'] = true;
          list.add(store);
        }
        if (list.isNotEmpty) return list;
      }
    } catch (_) {}

    // Fallback to Legacy Google Places Nearby Search for retail shops
    try {
      final uri = Uri.parse(
        'https://maps.googleapis.com/maps/api/place/nearbysearch/json'
        '?location=${center.latitude},${center.longitude}'
        '&radius=$radiusMeters'
        '&keyword=${Uri.encodeComponent('clothing electronics mobile pharmacy stationery footwear gift')}'
        '&key=$apiKey',
      );
      final resp = await http.get(uri).timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final results = data['results'] as List<dynamic>? ?? [];
        final list = <Map<String, dynamic>>[];
        for (final r in results) {
          if (r is! Map<String, dynamic>) continue;
          final name = (r['name'] as String?)?.trim() ?? '';
          if (name.isEmpty) continue;
          final types = (r['types'] as List<dynamic>? ?? [])
              .map((t) => t.toString().toLowerCase())
              .toList();
          if (types.any((t) =>
              t.contains('grocery') ||
              t.contains('supermarket') ||
              t.contains('vegetable') ||
              t.contains('convenience'))) {
            continue;
          }
          final geom = r['geometry'] as Map<String, dynamic>? ?? {};
          final loc = geom['location'] as Map<String, dynamic>? ?? {};
          final lat = (loc['lat'] as num?)?.toDouble();
          final lng = (loc['lng'] as num?)?.toDouble();
          if (lat == null || lng == null) continue;
          final straightKm =
              _haversineKm(center.latitude, center.longitude, lat, lng);
          if (straightKm > radiusKm) continue;
          final primaryType = types.firstWhere(
            (t) =>
                t != 'point_of_interest' &&
                t != 'establishment' &&
                t != 'store',
            orElse: () => types.isNotEmpty ? types.first : '',
          );
          if (!isNonGroceryShoppingStore(name, primaryType, '')) continue;
          final vicinity = (r['vicinity'] as String?) ?? 'Local Shop';
          final rating = (r['rating'] as num?)?.toDouble() ?? 0.0;
          final store = _buildShoppingStoreMap(
            rawName: name,
            shopType: primaryType,
            amenity: '',
            address: vicinity,
            lat: lat,
            lng: lng,
            straightKm: straightKm,
            radiusKm: radiusKm,
            importance: (rating / 5.0).clamp(0.5, 1.0),
          );
          store['fromGoogleMaps'] = true;
          list.add(store);
        }
        return list;
      }
    } catch (_) {}
    return [];
  }

  static Future<List<Map<String, dynamic>>> _fetchOverpassNearbyShoppingStores(
    LatLng center, {
    required double radiusKm,
  }) async {
    final queryRadiusMeters = (radiusKm.clamp(1.0, 3.5) * 1000).round();
    final query = '[out:json][timeout:5];'
        '('
        'nwr["shop"~"^(clothes|fashion|apparel|shoes|bag|luggage|electronics|mobile_phone|computer|books|stationery|chemist|cosmetics|beauty|gift|florist|hardware|houseware|sports|toys|pet|bicycle|watches|mall|department_store)\$"](around:$queryRadiusMeters,${center.latitude},${center.longitude});'
        'nwr["amenity"="pharmacy"](around:$queryRadiusMeters,${center.latitude},${center.longitude});'
        ');'
        'out center 80;';

    final endpoints = [
      'https://overpass-api.de/api/interpreter',
      'https://overpass.kumi.systems/api/interpreter',
    ];

    for (final ep in endpoints) {
      try {
        final resp = await http
            .post(
              Uri.parse(ep),
              headers: {
                'User-Agent': 'Workmate4u/1.0 (com.workmate4u.workmate4u)',
                'Content-Type': 'application/x-www-form-urlencoded',
              },
              body: {'data': query},
            )
            .timeout(const Duration(seconds: 4));
        if (resp.statusCode != 200) continue;
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final elements = data['elements'] as List<dynamic>? ?? [];
        if (elements.isEmpty) return [];

        final stores = <Map<String, dynamic>>[];
        for (final el in elements) {
          if (el is! Map<String, dynamic>) continue;
          final tags = el['tags'] as Map<String, dynamic>? ?? {};
          final rawName = (tags['name'] ?? tags['name:en'] ?? tags['brand'] ?? '')
              .toString()
              .trim();
          if (rawName.isEmpty || rawName.length < 2) continue;

          final shopType = (tags['shop'] ?? '').toString().toLowerCase();
          final amenity = (tags['amenity'] ?? '').toString().toLowerCase();
          if (!isNonGroceryShoppingStore(rawName, shopType, amenity)) continue;

          double? lat;
          double? lng;
          if (el['lat'] != null && el['lon'] != null) {
            lat = (el['lat'] as num).toDouble();
            lng = (el['lon'] as num).toDouble();
          } else if (el['center'] is Map) {
            final c = el['center'] as Map;
            lat = (c['lat'] as num?)?.toDouble();
            lng = (c['lon'] as num?)?.toDouble();
          }
          if (lat == null || lng == null) continue;

          final straightKm =
              _haversineKm(center.latitude, center.longitude, lat, lng);
          if (straightKm > radiusKm) continue;

          final addrParts = <String>[
            if ((tags['addr:housenumber'] ?? '').toString().trim().isNotEmpty)
              tags['addr:housenumber'].toString().trim(),
            if ((tags['addr:street'] ?? '').toString().trim().isNotEmpty)
              tags['addr:street'].toString().trim(),
            if ((tags['addr:suburb'] ?? tags['addr:neighbourhood'] ?? '')
                .toString()
                .trim()
                .isNotEmpty)
              (tags['addr:suburb'] ?? tags['addr:neighbourhood'])
                  .toString()
                  .trim(),
            if ((tags['addr:city'] ?? '').toString().trim().isNotEmpty)
              tags['addr:city'].toString().trim(),
          ];
          final addr = addrParts.isNotEmpty
              ? addrParts.join(', ')
              : (tags['addr:city'] ?? 'Local Shop').toString();

          stores.add(_buildShoppingStoreMap(
            rawName: rawName,
            shopType: shopType,
            amenity: amenity,
            address: addr,
            lat: lat,
            lng: lng,
            straightKm: straightKm,
            radiusKm: radiusKm,
            extraTags: tags,
          ));
        }
        return stores;
      } catch (_) {
        continue;
      }
    }
    return [];
  }

  /// Verified real non-grocery Shopping stores & retail hubs registry
  /// (Electronics, Fashion, Footwear, Books, Sports, Pharmacy, Malls).
  /// Strictly excludes supermarkets, kirana & vegetable shops.
  static const List<Map<String, dynamic>> _verifiedShoppingStoresRegistry = [
    {
      'name': 'Abhiruchi Mall & Multiplex',
      'shopType': 'shopping_mall',
      'amenity': '',
      'address': 'Sinhagad Road, Vadgaon Budruk, Pune 411041',
      'lat': 18.4638,
      'lng': 73.8169,
      'importance': 0.96,
    },
    {
      'name': 'Croma Electronics — Sinhagad Road',
      'shopType': 'electronics_store',
      'amenity': '',
      'address': 'Abhiruchi Mall, Sinhagad Rd, Vadgaon Bk, Pune',
      'lat': 18.4640,
      'lng': 73.8171,
      'importance': 0.95,
    },
    {
      'name': 'Reliance Digital — Kothrud',
      'shopType': 'electronics_store',
      'amenity': '',
      'address': 'Karve Road, Near Kothrud Stand, Pune 411038',
      'lat': 18.5042,
      'lng': 73.8136,
      'importance': 0.95,
    },
    {
      'name': 'Zudio — Sinhagad Road',
      'shopType': 'clothing_store',
      'amenity': '',
      'address': 'Manik Baug, Sinhagad Road, Pune 411051',
      'lat': 18.4744,
      'lng': 73.8226,
      'importance': 0.94,
    },
    {
      'name': 'Apollo Pharmacy — Ambegaon Bk',
      'shopType': 'pharmacy',
      'amenity': 'pharmacy',
      'address': 'Katraj-Dehu Bypass, Ambegaon Budruk, Pune 411046',
      'lat': 18.4569,
      'lng': 73.8419,
      'importance': 0.93,
    },
    {
      'name': 'Bata Footwear — Katraj',
      'shopType': 'shoe_store',
      'amenity': '',
      'address': 'Satara Road, Near Bharti Vidyapeeth, Katraj, Pune',
      'lat': 18.4578,
      'lng': 73.8548,
      'importance': 0.92,
    },
    {
      'name': 'Vijay Sales — Karve Road',
      'shopType': 'electronics_store',
      'amenity': '',
      'address': 'Karve Road, Erandwane, Pune 411004',
      'lat': 18.5105,
      'lng': 73.8342,
      'importance': 0.95,
    },
    {
      'name': 'City Pride Retail & Fashion Plaza',
      'shopType': 'clothing_store',
      'amenity': '',
      'address': 'Satara Road, Bibwewadi, Pune 411037',
      'lat': 18.4812,
      'lng': 73.8588,
      'importance': 0.92,
    },
    {
      'name': 'Crossword Book & Stationery Store',
      'shopType': 'book_store',
      'amenity': '',
      'address': 'Senapati Bapat Road, Shivajinagar, Pune 411016',
      'lat': 18.5326,
      'lng': 73.8294,
      'importance': 0.96,
    },
    {
      'name': 'Kumar Pacific Mall',
      'shopType': 'shopping_mall',
      'amenity': '',
      'address': 'Shankar Sheth Road, Swargate, Pune 411042',
      'lat': 18.5015,
      'lng': 73.8712,
      'importance': 0.96,
    },
    {
      'name': 'Westside — Pavillion Mall',
      'shopType': 'clothing_store',
      'amenity': '',
      'address': 'Senapati Bapat Road, Pune 411016',
      'lat': 18.5331,
      'lng': 73.8299,
      'importance': 0.96,
    },
    {
      'name': 'Decathlon Sports — Wakad',
      'shopType': 'sporting_goods_store',
      'amenity': '',
      'address': 'Mumbai-Bangalore Highway, Wakad, Pune 411057',
      'lat': 18.5988,
      'lng': 73.7618,
      'importance': 0.97,
    },
    {
      'name': 'Phoenix Marketcity Mall',
      'shopType': 'shopping_mall',
      'amenity': '',
      'address': 'Nagar Road, Viman Nagar, Pune 411014',
      'lat': 18.5621,
      'lng': 73.9167,
      'importance': 0.98,
    },
    {
      'name': 'Seasons Mall — Magarpatta',
      'shopType': 'shopping_mall',
      'amenity': '',
      'address': 'Magarpatta City, Hadapsar, Pune 411028',
      'lat': 18.5196,
      'lng': 73.9316,
      'importance': 0.97,
    },
  ];

  /// Fetches REAL nearby non-grocery Shopping stores (clothing, electronics,
  /// mobile, stationery, books, pharmacy, gifts, footwear, hardware, sports)
  /// within [radiusKm], strictly excluding kirana, vegetable shops & supermarkets.
  static Future<List<Map<String, dynamic>>> searchNearbyShoppingStores(
    LatLng center, {
    double radiusKm = 10.0,
    String areaFallback = 'Nearby Area',
  }) async {
    final all = <Map<String, dynamic>>[];

    for (final reg in _verifiedShoppingStoresRegistry) {
      final sLat = (reg['lat'] as num).toDouble();
      final sLng = (reg['lng'] as num).toDouble();
      final stKm = _haversineKm(center.latitude, center.longitude, sLat, sLng);
      if (stKm <= radiusKm) {
        final storeMap = _buildShoppingStoreMap(
          rawName: reg['name'] as String,
          shopType: reg['shopType'] as String,
          amenity: reg['amenity'] as String,
          address: reg['address'] as String,
          lat: sLat,
          lng: sLng,
          straightKm: stKm,
          radiusKm: radiusKm,
          importance: (reg['importance'] as num).toDouble(),
        );
        storeMap['fromVerifiedRegistry'] = true;
        all.add(storeMap);
      }
    }

    final futures = <Future<List<Map<String, dynamic>>>>[
      _fetchGooglePlacesShoppingStores(center, radiusKm: radiusKm)
          .timeout(const Duration(seconds: 4), onTimeout: () => []),
      _fetchOverpassNearbyShoppingStores(center, radiusKm: radiusKm)
          .timeout(const Duration(seconds: 4), onTimeout: () => []),
    ];

    for (final q in [
      'electronics',
      'clothing',
      'mobile',
      'pharmacy',
      'stationery',
      'footwear',
      'gift',
      'hardware',
      'mall',
    ]) {
      futures.add(_fetchPhotonShoppingStores(
        center,
        q,
        radiusKm: radiusKm,
        limit: 12,
      ).timeout(const Duration(seconds: 4), onTimeout: () => []));
    }

    try {
      final batches = await Future.wait(futures);
      for (final list in batches) {
        for (final s in list) {
          if (isNonGroceryShoppingStore(
            s['name'] as String? ?? '',
            s['shopType'] as String? ?? '',
            s['amenity'] as String? ?? '',
          )) {
            all.add(s);
          }
        }
      }
    } catch (_) {}

    final deduped = _mergeAndDedupeStores(all, maxResults: 50)
        .where((s) {
          final dist = ((s['distanceKm'] ?? 0.0) as num).toDouble();
          final straight = ((s['straightKm'] ?? 0.0) as num).toDouble();
          return dist <= radiusKm &&
              straight <= radiusKm &&
              isNonGroceryShoppingStore(
                s['name'] as String? ?? '',
                s['shopType'] as String? ?? '',
                s['amenity'] as String? ?? '',
              );
        })
        .toList();
    deduped.sort((a, b) =>
        ((b['ratingScore'] ?? 0.0) as num).compareTo((a['ratingScore'] ?? 0.0) as num));
    return deduped;
  }

  static Future<List<Map<String, dynamic>>> _fetchPhotonShoppingStores(
    LatLng center,
    String query, {
    required double radiusKm,
    int limit = 12,
  }) async {
    final results = <Map<String, dynamic>>[];
    try {
      final bbox = _buildBoundingBoxPhoton(center, radiusKm);
      final uri = Uri.parse(
        'https://photon.komoot.io/api/?q=${Uri.encodeComponent(query)}'
        '&lat=${center.latitude}&lon=${center.longitude}'
        '&bbox=$bbox&limit=$limit',
      );
      final resp = await http.get(uri, headers: {
        'User-Agent': 'Workmate4u/1.0 (com.workmate4u.workmate4u)',
        'Accept': 'application/json',
      }).timeout(const Duration(seconds: 5));

      if (resp.statusCode != 200) return results;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final features = data['features'] as List<dynamic>? ?? [];
      for (final f in features) {
        if (f is! Map<String, dynamic>) continue;
        final props = f['properties'] as Map<String, dynamic>? ?? {};
        final geom = f['geometry'] as Map<String, dynamic>? ?? {};
        final coords = geom['coordinates'] as List<dynamic>?;
        if (coords == null || coords.length < 2) continue;
        final lng = (coords[0] as num).toDouble();
        final lat = (coords[1] as num).toDouble();
        final straightKm =
            _haversineKm(center.latitude, center.longitude, lat, lng);
        if (straightKm > radiusKm) continue;

        final rawName = (props['name'] as String?)?.trim() ?? '';
        if (rawName.isEmpty || rawName.length < 2) continue;

        final osmVal = (props['osm_value'] as String?)?.toLowerCase() ?? '';
        final osmKey = (props['osm_key'] as String?)?.toLowerCase() ?? '';
        final shopType = osmKey == 'shop' ? osmVal : '';
        final amenity = osmKey == 'amenity' ? osmVal : '';
        if (!isNonGroceryShoppingStore(rawName, shopType, amenity)) continue;

        final addrParts = <String>[
          if ((props['street'] as String?)?.trim().isNotEmpty == true)
            (props['street'] as String).trim(),
          if (((props['suburb'] ?? props['district']) as String?)
                  ?.trim()
                  .isNotEmpty ==
              true)
            ((props['suburb'] ?? props['district']) as String).trim(),
          if ((props['city'] as String?)?.trim().isNotEmpty == true)
            (props['city'] as String).trim(),
        ];
        final addr =
            addrParts.isNotEmpty ? addrParts.join(', ') : 'Local Shop';
        final importance = (props['importance'] as num?)?.toDouble() ?? 0.0;

        results.add(_buildShoppingStoreMap(
          rawName: rawName,
          shopType: shopType,
          amenity: amenity,
          address: addr,
          lat: lat,
          lng: lng,
          straightKm: straightKm,
          radiusKm: radiusKm,
          importance: importance,
        ));
      }
    } catch (_) {}
    return results;
  }

  /// Fetches 100% REAL, verified nearby Grocery, Kirana, Supermarket & Vegetable stores
  /// strictly within [radiusKm] (default 10 km) of [center].
  /// Uses live OpenStreetMap, Photon, and Nominatim geodata.
  /// NEVER generates synthetic or fake coordinates.
  static Future<List<Map<String, dynamic>>> searchNearbyGroceryStores(
    LatLng center, {
    double radiusKm = 10.0,
    String areaFallback = 'Nearby Area',
  }) async {
    final all = <Map<String, dynamic>>[];

    // 1. Instant check against verified real stores registry within radiusKm
    for (final reg in _verifiedLocalStoresRegistry) {
      final sLat = (reg['lat'] as num).toDouble();
      final sLng = (reg['lng'] as num).toDouble();
      final stKm = _haversineKm(center.latitude, center.longitude, sLat, sLng);
      if (stKm <= radiusKm) {
        final storeMap = _buildStoreMap(
          rawName: reg['name'] as String,
          shopType: reg['shopType'] as String,
          amenity: reg['amenity'] as String,
          address: reg['address'] as String,
          lat: sLat,
          lng: sLng,
          straightKm: stKm,
          radiusKm: radiusKm,
          importance: (reg['importance'] as num).toDouble(),
        );
        storeMap['categories'] = reg['categories'];
        storeMap['fromVerifiedRegistry'] = true;
        all.add(storeMap);
      }
    }

    final apiKey = (googlePlacesApiKey.isNotEmpty ? googlePlacesApiKey : await getApiKey()).trim();
    final futures = <Future<List<Map<String, dynamic>>>>[];
    if (apiKey.isNotEmpty) {
      futures.add(_fetchGooglePlacesStores(center, radiusKm: radiusKm, query: 'grocery'));
      futures.add(_fetchGooglePlacesStores(center, radiusKm: radiusKm, query: 'supermarket'));
      futures.add(_fetchGooglePlacesStores(center, radiusKm: radiusKm, query: 'vegetables'));
      futures.add(_fetchGooglePlacesStores(center, radiusKm: radiusKm, query: 'kirana'));
    }

    for (final q in ['vegetables', 'grocery', 'supermarket', 'kirana', 'bhaji', 'vegetable shop']) {
      futures.add(_fetchPhotonGroceryStores(
        center,
        q,
        radiusKm: radiusKm,
        areaFallback: areaFallback,
        limit: 15,
      ));
    }

    futures.add(_fetchNominatimGroceryStores(
      center,
      'vegetables',
      radiusKm: radiusKm,
      areaFallback: areaFallback,
      limit: 10,
    ));

    futures.add(_fetchOverpassNearbyStores(center, radiusKm: radiusKm, areaFallback: areaFallback));

    try {
      final batches = await Future.wait(futures).timeout(const Duration(seconds: 4), onTimeout: () => []);
      for (final list in batches) {
        for (final s in list) {
          if (s['hasAllItems'] == true ||
              isAllItemsStore(
                s['name'] as String? ?? '',
                s['shopType'] as String? ?? '',
                s['amenity'] as String? ?? '',
              )) {
            all.add(s);
          }
        }
      }
    } catch (_) {}

    final deduped = _mergeAndDedupeStores(all, maxResults: 60)
        .where((s) {
          final dist = ((s['distanceKm'] ?? 0.0) as num).toDouble();
          final straight = ((s['straightKm'] ?? 0.0) as num).toDouble();
          return dist <= radiusKm && straight <= radiusKm;
        })
        .toList();
    // Sort strictly from top rated/prominent to lowest rated (without mentioning rate)
    deduped.sort((a, b) =>
        ((b['ratingScore'] ?? 0.0) as num).compareTo((a['ratingScore'] ?? 0.0) as num));
    return deduped;
  }

  /// Searches REAL map-verified stores matching [query] near [center] within [radiusKm].
  static Future<List<Map<String, dynamic>>> searchStoresByName(
    String query,
    LatLng center, {
    double radiusKm = 10.0,
    String areaFallback = 'Nearby Area',
    bool isShopping = false,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return [];

    // Check if user pasted a Google Maps link (e.g. maps.app.goo.gl, google.com/maps)
    if (q.startsWith('http://') ||
        q.startsWith('https://') ||
        q.contains('maps.app.goo.gl') ||
        q.contains('google.com/maps') ||
        q.contains('goo.gl/maps')) {
      final gStore = await resolveGoogleMapsUrl(q, userLocation: center);
      if (gStore != null) return [gStore];
    }

    final all = <Map<String, dynamic>>[];

    // 1. Instant check against verified local stores registry
    final qLower = q.toLowerCase();
    if (isShopping) {
      for (final reg in _verifiedShoppingStoresRegistry) {
        final sLat = (reg['lat'] as num).toDouble();
        final sLng = (reg['lng'] as num).toDouble();
        final stKm = _haversineKm(center.latitude, center.longitude, sLat, sLng);
        if (stKm <= radiusKm) {
          final nameLower = (reg['name'] as String).toLowerCase();
          final addrLower = (reg['address'] as String).toLowerCase();
          final typeLower = (reg['shopType'] as String).toLowerCase();
          if (nameLower.contains(qLower) ||
              addrLower.contains(qLower) ||
              typeLower.contains(qLower)) {
            final storeMap = _buildShoppingStoreMap(
              rawName: reg['name'] as String,
              shopType: reg['shopType'] as String,
              amenity: reg['amenity'] as String,
              address: reg['address'] as String,
              lat: sLat,
              lng: sLng,
              straightKm: stKm,
              radiusKm: radiusKm,
              importance: (reg['importance'] as num).toDouble(),
            );
            storeMap['fromVerifiedRegistry'] = true;
            all.add(storeMap);
          }
        }
      }
    } else {
      for (final reg in _verifiedLocalStoresRegistry) {
        final sLat = (reg['lat'] as num).toDouble();
        final sLng = (reg['lng'] as num).toDouble();
        final stKm = _haversineKm(center.latitude, center.longitude, sLat, sLng);
        if (stKm <= radiusKm) {
          final nameLower = (reg['name'] as String).toLowerCase();
          final addrLower = (reg['address'] as String).toLowerCase();
          final cats = (reg['categories'] as List<dynamic>? ?? [])
              .map((e) => e.toString().toLowerCase());
          if (nameLower.contains(qLower) ||
              addrLower.contains(qLower) ||
              cats.any((c) => c.contains(qLower))) {
            final storeMap = _buildStoreMap(
              rawName: reg['name'] as String,
              shopType: reg['shopType'] as String,
              amenity: reg['amenity'] as String,
              address: reg['address'] as String,
              lat: sLat,
              lng: sLng,
              straightKm: stKm,
              radiusKm: radiusKm,
              importance: (reg['importance'] as num).toDouble(),
            );
            storeMap['categories'] = reg['categories'];
            storeMap['fromVerifiedRegistry'] = true;
            all.add(storeMap);
          }
        }
      }
    }

    // 2. Query Google Places, Photon and Nominatim
    final apiKey = (googlePlacesApiKey.isNotEmpty ? googlePlacesApiKey : await getApiKey()).trim();
    try {
      final batches = await Future.wait<List<Map<String, dynamic>>>([
        if (apiKey.isNotEmpty)
          _fetchGooglePlacesTextSearch(center, q, radiusKm: radiusKm)
              .timeout(const Duration(seconds: 4), onTimeout: () => []),
        _fetchPhotonGroceryStores(
          center,
          q,
          radiusKm: radiusKm,
          areaFallback: areaFallback,
          restrictToShopTag: false,
          strictGroceryFilter: false,
          limit: 20,
        ).timeout(const Duration(seconds: 4), onTimeout: () => []),
        _fetchNominatimGroceryStores(
          center,
          q,
          radiusKm: radiusKm,
          areaFallback: areaFallback,
          strictGroceryFilter: false,
          limit: 15,
        ).timeout(const Duration(seconds: 4), onTimeout: () => []),
      ]);

      for (final list in batches) {
        for (final s in list) {
          if (isShopping) {
            final sName = (s['name'] as String? ?? '').toLowerCase();
            final fromGoogle = s['fromGoogleMaps'] == true;
            final sType = fromGoogle
                ? ''
                : (s['shopType'] as String? ?? '').toLowerCase();
            final sAmen = fromGoogle
                ? ''
                : (s['amenity'] as String? ?? '').toLowerCase();
            if (_isGroceryExcludedForShopping(sName, sType, sAmen)) continue;
            final updated = _buildShoppingStoreMap(
              rawName: s['name'] as String? ?? '',
              shopType: sType,
              amenity: sAmen,
              address: s['address'] as String? ?? 'Local Shop',
              lat: (s['lat'] as num).toDouble(),
              lng: (s['lng'] as num).toDouble(),
              straightKm: (s['straightKm'] as num? ?? 1.0).toDouble(),
              radiusKm: radiusKm,
            );
            all.add(updated);
          } else {
            all.add(s);
          }
        }
      }
    } catch (_) {}

    final deduped = _mergeAndDedupeStores(all, maxResults: 35)
        .where((s) {
          final dist = ((s['distanceKm'] ?? 0.0) as num).toDouble();
          final straight = ((s['straightKm'] ?? 0.0) as num).toDouble();
          return dist <= radiusKm && straight <= radiusKm;
        })
        .toList();
    deduped.sort((a, b) =>
        ((b['ratingScore'] ?? 0.0) as num).compareTo((a['ratingScore'] ?? 0.0) as num));
    return deduped;
  }
}

class _CuratedLocation {
  final String title;
  final String subtitle;
  final double lat;
  final double lon;
  final String type;
  final List<String> keywords;

  _CuratedLocation(
    this.title,
    this.subtitle,
    this.lat,
    this.lon,
    this.type,
    this.keywords,
  );

  LocationSearchResult toResult() => LocationSearchResult(
        title: title,
        subtitle: subtitle,
        lat: lat,
        lon: lon,
        type: type,
      );
}

class _ScoredResult {
  final LocationSearchResult result;
  final int score;
  _ScoredResult(this.result, this.score);
}
