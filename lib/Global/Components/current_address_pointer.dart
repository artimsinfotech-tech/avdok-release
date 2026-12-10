import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:webview_all/webview_all.dart';
import '../../services/globals.dart';
import '../../services/map_service.dart';

/// Result returned when user confirms a location.
class PickedLocation {
  final double latitude;
  final double longitude;
  final String? address;
  const PickedLocation({
    required this.latitude,
    required this.longitude,
    this.address,
  });
}

/// Opens the location picker dialog.
/// Returns [PickedLocation] when confirmed, null if dismissed.
Future<PickedLocation?> showLocationPicker(BuildContext context) {
  return showDialog<PickedLocation>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _LocationPickerDialog(),
  );
}

// Whether to use native GoogleMap widget
bool get _useNativeMap =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

class _LocationPickerDialog extends StatefulWidget {
  const _LocationPickerDialog();
  @override
  State<_LocationPickerDialog> createState() => _LocationPickerDialogState();
}

/// Opens a read-only location viewer dialog with just a map and marker.
Future<void> showLocationViewer(
  BuildContext context, {
  required double latitude,
  required double longitude,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _LocationViewerDialog(latitude: latitude, longitude: longitude),
  );
}

class _LocationViewerDialog extends StatefulWidget {
  final double latitude;
  final double longitude;
  const _LocationViewerDialog({
    required this.latitude,
    required this.longitude,
  });
  @override
  State<_LocationViewerDialog> createState() => _LocationViewerDialogState();
}

class _LocationViewerDialogState extends State<_LocationViewerDialog> {
  GoogleMapController? _mapController;
  WebViewController? _webController;

  @override
  void initState() {
    super.initState();
    if (!_useNativeMap) {
      _webController = _buildWebController();
    }
  }

  WebViewController _buildWebController() {
    final html =
        '''
<!DOCTYPE html><html><head>
<meta charset="utf-8"/>
<style>html,body,#map{width:100%;height:100%;margin:0;padding:0;}</style>
</head><body>
<div id="map"></div>
<script>
var map, marker;
function initMap() {
  var pos = {lat: ${widget.latitude}, lng: ${widget.longitude}};
  map = new google.maps.Map(document.getElementById('map'), {
    center: pos, zoom: 16,
    zoomControl: true, mapTypeControl: false,
    streetViewControl: false, fullscreenControl: false
  });
  marker = new google.maps.Marker({position: pos, map: map, draggable: false});
}
</script>
<script src="https://maps.googleapis.com/maps/api/js?key=${AppKeys.googleMapsApiKey}&callback=initMap" async defer></script>
</body></html>''';
    return WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..loadHtmlString(html);
  }

  @override
  void dispose() {
    _mapController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = MediaQuery.of(context).size;
    final dw = (size.width * 0.9).clamp(320.0, 600.0);
    final dh = (size.height * 0.85).clamp(420.0, 700.0);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: dw,
        height: dh,
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: cs.outline.withValues(alpha: 0.4)),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.location_on_rounded, color: cs.primary, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Location',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                    iconSize: 20,
                    style: IconButton.styleFrom(
                      padding: const EdgeInsets.all(6),
                      minimumSize: const Size(32, 32),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _useNativeMap
                  ? GoogleMap(
                      initialCameraPosition: CameraPosition(
                        target: LatLng(widget.latitude, widget.longitude),
                        zoom: 16,
                      ),
                      onMapCreated: (c) => _mapController = c,
                      markers: {
                        Marker(
                          markerId: const MarkerId('location'),
                          position: LatLng(widget.latitude, widget.longitude),
                        ),
                      },
                    )
                  : _webController != null
                  ? WebViewWidget(controller: _webController!)
                  : const SizedBox.expand(),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocationPickerDialogState extends State<_LocationPickerDialog> {
  GoogleMapController? _mapController;
  WebViewController? _webController;

  double? _currentLat, _currentLng;
  double? _pickedLat, _pickedLng;
  String? _pickedAddress;

  bool _loadingLocation = true;
  bool _loadingAddress = false;
  bool _confirming = false;
  String? _error;

  static const _defaultLat = 20.5937;
  static const _defaultLng = 78.9629;

  @override
  void initState() {
    super.initState();
    _fetchLocation();
  }

  Future<void> _fetchLocation() async {
    setState(() {
      _loadingLocation = true;
      _error = null;
    });
    try {
      Position pos;
      if (kIsWeb) {
        pos = await Geolocator.getCurrentPosition();
      } else {
        pos = await MapService.getCurrentLocation();
      }
      setState(() {
        _currentLat = pos.latitude;
        _currentLng = pos.longitude;
        _pickedLat = pos.latitude;
        _pickedLng = pos.longitude;
        _loadingLocation = false;
      });
      _moveCameraTo(pos.latitude, pos.longitude);
      _resolveAddress(pos.latitude, pos.longitude);
    } catch (e) {
      // `e` may be a thrown String (from MapService) or an Exception.
      final msg = e is String
          ? e
          : e.toString().replaceFirst('Exception: ', '');
      setState(() {
        _error = msg;
        _loadingLocation = false;
      });
    }
  }

  void _moveCameraTo(double lat, double lng) {
    if (_useNativeMap) {
      _mapController?.animateCamera(
        CameraUpdate.newLatLngZoom(LatLng(lat, lng), 16),
      );
    } else {
      _webController?.runJavaScript('moveMap($lat, $lng)');
    }
  }

  Future<void> _resolveAddress(double lat, double lng) async {
    setState(() {
      _loadingAddress = true;
      _pickedAddress = null;
    });
    final addr = await MapService.getAddressFromLatLng(lat, lng);
    if (mounted) {
      setState(() {
        _pickedAddress = addr;
        _loadingAddress = false;
      });
    }
  }

  void _onNativeMapTap(LatLng pos) {
    setState(() {
      _pickedLat = pos.latitude;
      _pickedLng = pos.longitude;
    });
    _resolveAddress(pos.latitude, pos.longitude);
  }

  void _recenter() {
    if (_currentLat != null) {
      _moveCameraTo(_currentLat!, _currentLng!);
    } else {
      _fetchLocation();
    }
  }

  // Build the HTML page for desktop WebView.
  // The shell (CSS + Google Maps script tag) is cached once because it never
  // changes; only the init position varies per dialog open.
  static const String _mapHtmlShell = '''
<!DOCTYPE html><html><head>
<meta charset="utf-8"/>
<style>html,body,#map{width:100%;height:100%;margin:0;padding:0;}</style>
</head><body>
<div id="map"></div>
<script>
var map, marker;
function initMap() {
  var pos = {lat: __INIT_LAT__, lng: __INIT_LNG__};
  map = new google.maps.Map(document.getElementById('map'), {
    center: pos, zoom: 16,
    zoomControl: true, mapTypeControl: false,
    streetViewControl: false, fullscreenControl: false
  });
  marker = new google.maps.Marker({position: pos, map: map, draggable: false});
  map.addListener('click', function(e) {
    var lat = e.latLng.lat(), lng = e.latLng.lng();
    marker.setPosition(e.latLng);
    PickedChannel.postMessage(lat + ',' + lng);
  });
}
function moveMap(lat, lng) {
  var pos = {lat: lat, lng: lng};
  map.panTo(pos);
  marker.setPosition(pos);
}
</script>
<script src="https://maps.googleapis.com/maps/api/js?key=__API_KEY__&callback=initMap" async defer></script>
</body></html>
''';

  String _buildMapHtml(double initLat, double initLng) {
    return _mapHtmlShell
        .replaceAll('__INIT_LAT__', initLat.toString())
        .replaceAll('__INIT_LNG__', initLng.toString())
        .replaceAll('__API_KEY__', AppKeys.googleMapsApiKey);
  }

  WebViewController _buildWebController(double lat, double lng) {
    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'PickedChannel',
        onMessageReceived: (msg) {
          final parts = msg.message.split(',');
          if (parts.length == 2) {
            final lat = double.tryParse(parts[0]);
            final lng = double.tryParse(parts[1]);
            if (lat != null && lng != null) {
              setState(() {
                _pickedLat = lat;
                _pickedLng = lng;
              });
              _resolveAddress(lat, lng);
            }
          }
        },
      )
      ..loadHtmlString(_buildMapHtml(lat, lng));
    return ctrl;
  }

  @override
  void dispose() {
    _mapController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final size = MediaQuery.of(context).size;
    final dw = (size.width * 0.9).clamp(320.0, 600.0);
    final dh = (size.height * 0.85).clamp(420.0, 700.0);

    // Init WebViewController once location is known
    if (!_useNativeMap &&
        _webController == null &&
        _currentLat != null &&
        !_loadingLocation) {
      _webController = _buildWebController(_currentLat!, _currentLng!);
    }

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: dw,
        height: dh,
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: cs.outline.withValues(alpha: 0.4)),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.location_on_rounded, color: cs.primary, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Set Office Location',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                    iconSize: 20,
                    style: IconButton.styleFrom(
                      padding: const EdgeInsets.all(6),
                      minimumSize: const Size(32, 32),
                    ),
                  ),
                ],
              ),
            ),

            // Map area
            Expanded(
              child: Stack(
                children: [
                  // Map
                  if (_useNativeMap)
                    GoogleMap(
                      initialCameraPosition: CameraPosition(
                        target: LatLng(
                          _currentLat ?? _defaultLat,
                          _currentLng ?? _defaultLng,
                        ),
                        zoom: _currentLat != null ? 16 : 5,
                      ),
                      onMapCreated: (c) => _mapController = c,
                      onTap: _onNativeMapTap,
                      myLocationEnabled: true,
                      myLocationButtonEnabled: false,
                      zoomControlsEnabled: false,
                      markers: {
                        if (_pickedLat != null)
                          Marker(
                            markerId: const MarkerId('picked'),
                            position: LatLng(_pickedLat!, _pickedLng!),
                          ),
                      },
                    )
                  else if (_webController != null)
                    WebViewWidget(controller: _webController!)
                  else
                    const SizedBox.expand(),

                  // Loading overlay
                  if (_loadingLocation)
                    Container(
                      color: cs.surface.withValues(alpha: 0.75),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(color: cs.primary),
                            const SizedBox(height: 10),
                            Text(
                              'Getting your location…',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),

                  // Error overlay
                  if (_error != null && !_loadingLocation)
                    Container(
                      color: cs.surface.withValues(alpha: 0.88),
                      padding: const EdgeInsets.all(20),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.location_off_rounded,
                              color: cs.error,
                              size: 36,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              _error!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.error,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            if (_error!.contains('permanently'))
                              FilledButton.tonal(
                                onPressed: () => Geolocator.openAppSettings(),
                                child: const Text('Open Settings'),
                              )
                            else
                              FilledButton.tonal(
                                onPressed: _fetchLocation,
                                child: const Text('Retry'),
                              ),
                          ],
                        ),
                      ),
                    ),

                  // Recenter FAB
                  if (!_loadingLocation && _error == null)
                    Positioned(
                      bottom: 12,
                      left: 12,
                      child: FloatingActionButton.small(
                        heroTag: 'recenter',
                        onPressed: _recenter,
                        backgroundColor: theme.brightness == Brightness.dark
                            ? Colors.white
                            : Colors.black,
                        foregroundColor: theme.brightness == Brightness.dark
                            ? Colors.black
                            : Colors.white,
                        tooltip: 'Recenter',
                        child: const Icon(Icons.my_location_rounded),
                      ),
                    ),

                  // Tap hint
                  if (!_loadingLocation && _error == null)
                    Positioned(
                      top: 10,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Text(
                            'Tap map to select location',
                            style: TextStyle(color: Colors.white, fontSize: 12),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Bottom: coords + address + confirm
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: cs.outline.withValues(alpha: 0.4)),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_pickedLat != null) ...[
                    Row(
                      children: [
                        Icon(
                          Icons.pin_drop_outlined,
                          size: 14,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${_pickedLat!.toStringAsFixed(6)}, ${_pickedLng!.toStringAsFixed(6)}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.location_on_outlined,
                          size: 14,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _loadingAddress
                              ? LinearProgressIndicator(
                                  minHeight: 8,
                                  borderRadius: BorderRadius.circular(4),
                                )
                              : Text(
                                  _pickedAddress ?? 'Address not found',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: _pickedAddress != null
                                        ? cs.onSurface
                                        : cs.onSurfaceVariant,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  FilledButton.icon(
                    onPressed: _pickedLat == null || _confirming
                        ? null
                        : () {
                            setState(() => _confirming = true);
                            Navigator.of(context).pop(
                              PickedLocation(
                                latitude: _pickedLat!,
                                longitude: _pickedLng!,
                                address: _pickedAddress,
                              ),
                            );
                          },
                    icon: _confirming
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: cs.onPrimary,
                            ),
                          )
                        : const Icon(Icons.check_rounded, size: 18),
                    label: Text(
                      _confirming ? 'Confirming…' : 'Confirm Location',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
