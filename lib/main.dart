import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:syncfusion_flutter_maps/maps.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '여행 그림 일기',
      theme: ThemeData(primarySwatch: Colors.blue),
      home: const MapScreen(),
    );
  }
}

class RegionData {
  final String code;
  final String name;
  final List<dynamic> coordinates;

  RegionData(this.code, this.name, this.coordinates);
}

// -----------------------------------------------------
// 공통 좌표 계산 유틸
// -----------------------------------------------------
class CoordUtils {
  static Map<String, double> getBounds(List<dynamic> coordinates) {
    var polygon = coordinates[0][0] is List ? coordinates[0] : coordinates;

    double minX = double.infinity, maxX = -double.infinity;
    double minY = double.infinity, maxY = -double.infinity;

    for (var p in polygon) {
      double x = double.parse(p[0].toString());
      double y = double.parse(p[1].toString());
      minX = x < minX ? x : minX;
      maxX = x > maxX ? x : maxX;
      minY = y < minY ? y : minY;
      maxY = y > maxY ? y : maxY;
    }

    return {'minX': minX, 'maxX': maxX, 'minY': minY, 'maxY': maxY};
  }

  static Map<String, double> getTransform(
      Size size, Map<String, double> bounds) {
    const padding = 20.0;
    final minX = bounds['minX']!;
    final maxX = bounds['maxX']!;
    final minY = bounds['minY']!;
    final maxY = bounds['maxY']!;

    final scaleX = (size.width - padding * 2) / (maxX - minX);
    final scaleY = (size.height - padding * 2) / (maxY - minY);
    final scale = scaleX < scaleY ? scaleX : scaleY;

    // 중앙 정렬 offset
    final offsetX = (size.width - (maxX - minX) * scale) / 2;
    final offsetY = (size.height - (maxY - minY) * scale) / 2;

    return {'scale': scale, 'offsetX': offsetX, 'offsetY': offsetY};
  }

  /// latLng → pixel
  static Offset toPixel(double lat, double lon, Size size,
      Map<String, double> bounds, Map<String, double> transform) {
    final scale = transform['scale']!;
    final offsetX = transform['offsetX']!;
    final offsetY = transform['offsetY']!;
    final minX = bounds['minX']!;
    final minY = bounds['minY']!;

    final x = (lon - minX) * scale + offsetX;
    final y = size.height - ((lat - minY) * scale + offsetY);
    return Offset(x, y);
  }

  /// pixel → latLng
  static MapLatLng toLatLng(Offset o, Size size, Map<String, double> bounds,
      Map<String, double> transform) {
    final scale = transform['scale']!;
    final offsetX = transform['offsetX']!;
    final offsetY = transform['offsetY']!;
    final minX = bounds['minX']!;
    final minY = bounds['minY']!;

    final lon = (o.dx - offsetX) / scale + minX;
    final lat = (size.height - o.dy - offsetY) / scale + minY;
    return MapLatLng(lat, lon);
  }

  /// 폴리곤 Path 생성
  static Path buildRegionPath(
      List<dynamic> coordinates, Size size,
      Map<String, double> bounds, Map<String, double> transform) {
    var polygon = coordinates[0][0] is List ? coordinates[0] : coordinates;
    final path = Path();

    for (int i = 0; i < polygon.length; i++) {
      final pt = toPixel(
        double.parse(polygon[i][1].toString()),
        double.parse(polygon[i][0].toString()),
        size,
        bounds,
        transform,
      );
      if (i == 0) path.moveTo(pt.dx, pt.dy);
      else path.lineTo(pt.dx, pt.dy);
    }

    path.close();
    return path;
  }
}

// -----------------------------------------------------
// 1. 메인 화면
// -----------------------------------------------------
class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  MapShapeSource? _shapeSource;
  List<RegionData> _regions = [];
  final Map<String, List<MapPolyline>> _savedLines = {};
  late MapZoomPanBehavior _zoomPanBehavior;
  double _currentZoom = 1.0;

  @override
  void initState() {
    super.initState();
    _zoomPanBehavior = MapZoomPanBehavior()
      ..enableMouseWheelZooming = true
      ..enablePanning = true
      ..enablePinching = true
      ..zoomLevel = 1.0;
    _loadRegionData();
  }

  double get _polylineWidth => (_currentZoom * 0.8).clamp(0.3, 3.0);

  List<MapLatLng> _simplifyPoints(List<MapLatLng> points, double zoom) {
    if (points.length < 3) return points;
    int step = (4.0 / zoom).round().clamp(1, 10);
    if (step == 1) return points;
    List<MapLatLng> simplified = [];
    for (int i = 0; i < points.length; i++) {
      if (i % step == 0 || i == points.length - 1) simplified.add(points[i]);
    }
    return simplified;
  }

  Future<void> _loadRegionData() async {
    String jsonString = await rootBundle.loadString('assets/TL_SCCO_SIG.json');
    Map<String, dynamic> data = jsonDecode(jsonString);
    List<RegionData> temp = [];
    for (var feature in data['features']) {
      temp.add(RegionData(
        feature['properties']['SIG_CD'].toString(),
        feature['properties']['SIG_KOR_NM'].toString(),
        feature['geometry']['coordinates'],
      ));
    }
    setState(() {
      _regions = temp;
      _updateShapeSource();
    });
  }

  void _updateShapeSource() {
    _shapeSource = MapShapeSource.asset(
      'assets/TL_SCCO_SIG.json',
      shapeDataField: 'SIG_CD',
      dataCount: _regions.length,
      primaryValueMapper: (i) => _regions[i].code,
      shapeColorValueMapper: (i) =>
          _savedLines.containsKey(_regions[i].code) ? 'O' : 'X',
      shapeColorMappers: [
        MapColorMapper(value: 'X', color: Colors.grey[200]!),
        MapColorMapper(value: 'O', color: Colors.amber[100]!),
      ],
    );
  }

  void _updateZoom() {
    Future.microtask(() {
      final zoom = _zoomPanBehavior.zoomLevel;
      if (zoom != _currentZoom && mounted) {
        setState(() => _currentZoom = zoom);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('나만의 대한민국 지도')),
      body: _shapeSource == null
          ? const Center(child: CircularProgressIndicator())
          : Listener(
              onPointerSignal: (_) => _updateZoom(),
              onPointerUp: (_) => _updateZoom(),
              onPointerMove: (_) => _updateZoom(),
              child: SfMaps(
                layers: [
                  MapShapeLayer(
                    source: _shapeSource!,
                    zoomPanBehavior: _zoomPanBehavior,
                    strokeColor: Colors.white,
                    strokeWidth: 1.0,
                    tooltipSettings:
                        const MapTooltipSettings(color: Colors.black87),
                    selectionSettings:
                        const MapSelectionSettings(color: Colors.pinkAccent),
                    shapeTooltipBuilder: (context, index) => Padding(
                      padding: const EdgeInsets.all(6),
                      child: Text(
                        _regions[index].name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    sublayers: [
                      for (var code in _savedLines.keys)
                        MapPolylineLayer(
                          polylines: Set.from(
                            _savedLines[code]!.map(
                              (p) => MapPolyline(
                                points: _simplifyPoints(p.points, _currentZoom),
                                color: Colors.black,
                                width: _polylineWidth,
                              ),
                            ),
                          ),
                          color: Colors.black,
                          width: _polylineWidth,
                        ),
                    ],
                    onSelectionChanged: (index) async {
                      String code = _regions[index].code;
                      final result = await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => DrawingScreen(
                            regionName: _regions[index].name,
                            coordinates: _regions[index].coordinates,
                            initialLines: _savedLines[code] ?? [],
                          ),
                        ),
                      );
                      if (result == 'delete') {
                        setState(() {
                          _savedLines.remove(code);
                          _updateShapeSource();
                        });
                      } else if (result is List<MapPolyline>) {
                        setState(() {
                          _savedLines[code] = result;
                          _updateShapeSource();
                        });
                      }
                    },
                  ),
                ],
              ),
            ),
    );
  }
}

// -----------------------------------------------------
// 2. 드로잉 화면
// -----------------------------------------------------
class DrawingScreen extends StatefulWidget {
  final String regionName;
  final List<dynamic> coordinates;
  final List<MapPolyline> initialLines;

  const DrawingScreen({
    super.key,
    required this.regionName,
    required this.coordinates,
    required this.initialLines,
  });

  @override
  State<DrawingScreen> createState() => _DrawingScreenState();
}

class _DrawingScreenState extends State<DrawingScreen> {
  List<Offset?> points = [];
  Size? canvasSize;
  bool _initialized = false;

  List<Offset?> _latLngToPoints(
      List<MapPolyline> lines, List<dynamic> coordinates, Size size) {
    if (lines.isEmpty) return [];

    final bounds = CoordUtils.getBounds(coordinates);
    final transform = CoordUtils.getTransform(size, bounds);
    List<Offset?> result = [];

    for (var line in lines) {
      for (var ll in line.points) {
        result.add(CoordUtils.toPixel(
            ll.latitude, ll.longitude, size, bounds, transform));
      }
      result.add(null);
    }

    return result;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.regionName)),
      body: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) {
                canvasSize = c.biggest;

                if (!_initialized) {
                  _initialized = true;
                  if (widget.initialLines.isNotEmpty) {
                    points = _latLngToPoints(
                      widget.initialLines,
                      widget.coordinates,
                      canvasSize!,
                    );
                  }
                }

                return GestureDetector(
                  onPanUpdate: (d) =>
                      setState(() => points.add(d.localPosition)),
                  onPanEnd: (_) => setState(() => points.add(null)),
                  child: CustomPaint(
                    painter: MyPainter(points, widget.coordinates),
                    size: Size.infinite,
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton(
                  onPressed: () => setState(() => points.clear()),
                  child: const Text('초기화'),
                ),
                ElevatedButton(
                  onPressed: () {
                    if (points.isEmpty) {
                      Navigator.pop(context, 'delete');
                      return;
                    }

                    final bounds =
                        CoordUtils.getBounds(widget.coordinates);
                    final transform =
                        CoordUtils.getTransform(canvasSize!, bounds);
                    final regionPath = CoordUtils.buildRegionPath(
                        widget.coordinates, canvasSize!, bounds, transform);

                    List<MapPolyline> result = [];
                    List<MapLatLng> line = [];

                    for (var p in points) {
                      if (p == null) {
                        if (line.length > 1) {
                          result.add(MapPolyline(points: [...line]));
                        }
                        line.clear();
                      } else {
                        if (regionPath.contains(p)) {
                          line.add(CoordUtils.toLatLng(
                              p, canvasSize!, bounds, transform));
                        } else {
                          if (line.length > 1) {
                            result.add(MapPolyline(points: [...line]));
                          }
                          line.clear();
                        }
                      }
                    }

                    if (line.length > 1) {
                      result.add(MapPolyline(points: line));
                    }

                    Navigator.pop(
                        context, result.isEmpty ? 'delete' : result);
                  },
                  child: const Text('저장'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------
// 3. 클리퍼
// -----------------------------------------------------
class RegionClipper extends CustomClipper<Path> {
  final List<dynamic> coordinates;

  RegionClipper(this.coordinates);

  @override
  Path getClip(Size size) {
    final bounds = CoordUtils.getBounds(coordinates);
    final transform = CoordUtils.getTransform(size, bounds);
    return CoordUtils.buildRegionPath(coordinates, size, bounds, transform);
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => true;
}

// -----------------------------------------------------
// 4. Painter
// -----------------------------------------------------
class MyPainter extends CustomPainter {
  final List<Offset?> points;
  final List<dynamic> coordinates;

  MyPainter(this.points, this.coordinates);

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = CoordUtils.getBounds(coordinates);
    final transform = CoordUtils.getTransform(size, bounds);
    final regionPath =
        CoordUtils.buildRegionPath(coordinates, size, bounds, transform);

    // 1. 바깥 배경
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()..color = Colors.grey[300]!,
    );

    // 2. 지역 안쪽 흰 배경
    canvas.drawPath(regionPath, Paint()..color = Colors.white);

    // 3. 지역 외곽선
    canvas.drawPath(
      regionPath,
      Paint()
        ..color = Colors.grey[700]!
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );

    // 4. 사용자 드로잉 (지역 안에만 클리핑)
    canvas.save();
    canvas.clipPath(regionPath);

    final drawPaint = Paint()
      ..color = Colors.black
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < points.length - 1; i++) {
      if (points[i] != null && points[i + 1] != null) {
        canvas.drawLine(points[i]!, points[i + 1]!, drawPaint);
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}