import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../theme/moovi_tokens.dart';

enum VehicleKind { voiture, moto }

/// Type de véhicule d'un chauffeur renvoyé par l'API
/// (`vehicleType` : « moto » ou « voiture »).
VehicleKind vehicleKindFromData(Map<String, dynamic> data) {
  for (final key in const ['vehicleType', 'rideType', 'type']) {
    final v = data[key]?.toString().toLowerCase();
    if (v == null || v.isEmpty) continue;
    if (v.contains('moto')) return VehicleKind.moto;
    return VehicleKind.voiture;
  }
  return VehicleKind.voiture;
}

/// Type de véhicule d'une catégorie de course (« voiture » / « moto »).
VehicleKind vehicleKindForRideType(String? rideType) =>
    rideType?.toLowerCase() == 'moto' ? VehicleKind.moto : VehicleKind.voiture;

/// Illustration du véhicule vu de dessus (suivi de course, maquettes 81-101) :
/// voiture blanche ou moto marron. Images dessinées pour Moovi, remplaçables.
String vehicleTopAsset(VehicleKind kind) => kind == VehicleKind.moto
    ? 'assets/images/moto_top.png'
    : 'assets/images/car_top_white.png';

/// Icônes de la carte : voitures orange vues de dessus et petits scooters
/// marron (accueil), véhicule du chauffeur sur pastille orange (suivi),
/// position du client (rond orange-rouge à flèche blanche) et destination
/// (point noir cerclé d'orange).
class VehicleMarkerIcons {
  VehicleMarkerIcons._();

  static BitmapDescriptor car =
      BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange);
  static BitmapDescriptor moto =
      BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange);
  static BitmapDescriptor driverCar =
      BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange);
  static BitmapDescriptor driverMoto =
      BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange);
  static BitmapDescriptor pickup =
      BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange);
  static BitmapDescriptor destination = BitmapDescriptor.defaultMarker;

  static bool _loaded = false;

  /// Chauffeur disponible (carte d'accueil).
  static BitmapDescriptor forKind(VehicleKind kind) =>
      kind == VehicleKind.moto ? moto : car;

  /// Chauffeur de la course suivie.
  static BitmapDescriptor driverForKind(VehicleKind kind) =>
      kind == VehicleKind.moto ? driverMoto : driverCar;

  /// Charge les icônes une seule fois pour toute l'app.
  static Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      car = await _asset('assets/icon/car4.png', 30);
      moto = await _asset('assets/images/moto_marker.png', 28);
      driverCar = await _asset('assets/images/marker_driver_car.png', 46);
      driverMoto = await _asset('assets/images/marker_driver_moto.png', 46);
      pickup = await _locationMarker();
      destination = await _dotMarker(MooviColors2.ink, MooviColors2.accent);
    } catch (e) {
      _loaded = false;
      debugPrint('Icônes véhicules indisponibles : $e');
    }
  }

  static Future<BitmapDescriptor> _asset(String path, double size) =>
      BitmapDescriptor.asset(
        ImageConfiguration(size: Size(size, size)),
        path,
        width: size,
        height: size,
      );

  /// Rond orange-rouge cerclé de blanc avec une flèche de navigation.
  static Future<BitmapDescriptor> _locationMarker() async {
    const logical = 30.0;
    const scale = 3.0;
    const size = logical * scale;
    const icon = Icons.near_me_rounded;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const center = Offset(size / 2, size / 2);
    canvas.drawCircle(
      center.translate(0, 3),
      size / 2 - 2,
      Paint()
        ..color = const Color(0x33000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawCircle(center, size / 2 - 3, Paint()..color = Colors.white);
    canvas.drawCircle(
        center, size / 2 - 9, Paint()..color = MooviColors2.action);

    final painter = TextPainter(textDirection: TextDirection.ltr)
      ..text = TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontSize: size * 0.46,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          color: Colors.white,
        ),
      )
      ..layout();
    painter.paint(
      canvas,
      Offset((size - painter.width) / 2, (size - painter.height) / 2),
    );
    return _toDescriptor(recorder, size, logical);
  }

  /// Rond plein entouré d'un anneau (destination).
  static Future<BitmapDescriptor> _dotMarker(Color fill, Color ring) async {
    const logical = 24.0;
    const scale = 3.0;
    const size = logical * scale;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const center = Offset(size / 2, size / 2);
    canvas.drawCircle(center, size / 2 - 1, Paint()..color = ring);
    canvas.drawCircle(center, size / 2 - 15, Paint()..color = fill);
    return _toDescriptor(recorder, size, logical);
  }

  static Future<BitmapDescriptor> _toDescriptor(
      ui.PictureRecorder recorder, double size, double logical) async {
    final image =
        await recorder.endRecording().toImage(size.toInt(), size.toInt());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.bytes(
      bytes!.buffer.asUint8List(),
      width: logical,
      height: logical,
    );
  }
}
