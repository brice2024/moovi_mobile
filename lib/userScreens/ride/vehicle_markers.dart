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

/// Icônes de la carte : voitures grises vues de dessus (image de la maquette
/// Figma, avant vers le haut pour suivre le cap) et petits scooters marron,
/// position du client (rond orange-rouge à flèche blanche) et destination
/// (point noir cerclé d'orange). Le chauffeur de la course suivie utilise la
/// même voiture grise, un peu plus grande.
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
      // Voiture grise 3D de la maquette avec ombre douce (image 163 × 300 :
      // proportions conservées, un carré l'écraserait).
      car = await _asset(_carAsset, 20, height: 36.8);
      moto = await _asset('assets/images/moto_marker.png', 28);
      driverCar = await _asset(_carAsset, 25, height: 46);
      driverMoto = await _asset('assets/images/marker_driver_moto.png', 46);
      pickup = await _locationMarker();
      destination = await _dotMarker(MooviColors2.ink, MooviColors2.accent);
    } catch (e) {
      _loaded = false;
      debugPrint('Icônes véhicules indisponibles : $e');
    }
  }

  /// Voiture grise vue de dessus (maquette Figma, « pngwing 1.svg » : image
  /// intégrée de 771 × 358 px), tournée avant vers le haut, réduite à 256 px
  /// de haut, ombre douce intégrée pour rester visible sur la carte claire.
  static const _carAsset = 'assets/images/car_grey.png';

  /// Icône depuis un fichier, en taille logique [width] × [height]
  /// (carrée si [height] est omise).
  static Future<BitmapDescriptor> _asset(String path, double width,
      {double? height}) {
    final h = height ?? width;
    return BitmapDescriptor.asset(
      ImageConfiguration(size: Size(width, h)),
      path,
      width: width,
      height: h,
    );
  }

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
