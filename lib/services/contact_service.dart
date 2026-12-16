import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Appel téléphonique et ouverture de liens externes (WhatsApp, e-mail).
class ContactService {
  ContactService._();

  /// Ouvre le composeur du téléphone. Affiche un message si impossible.
  static Future<void> call(BuildContext context, String? phone) async {
    final number = phone?.replaceAll(RegExp(r'[^0-9+]'), '') ?? '';
    final messenger = ScaffoldMessenger.of(context);
    if (number.isEmpty) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Numéro de téléphone indisponible')));
      return;
    }
    var ok = false;
    try {
      ok = await launchUrl(Uri(scheme: 'tel', path: number));
    } catch (_) {
      // Aucune application d'appel (tablette, émulateur) ou lien refusé.
    }
    if (!ok) {
      messenger.showSnackBar(SnackBar(
          content: Text('Impossible de lancer l\'appel : composez le $number.')));
    }
  }

  /// Ouvre un lien dans l'application adaptée (navigateur, WhatsApp, e-mail).
  static Future<void> open(BuildContext context, String url) async {
    final messenger = ScaffoldMessenger.of(context);
    var ok = false;
    try {
      ok = await launchUrl(Uri.parse(url),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      // Lien mal formé ou aucune application pour l'ouvrir.
    }
    if (!ok) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Impossible d\'ouvrir ce lien sur cet appareil.')));
    }
  }

  /// Distance routière approximative (km) : vol d'oiseau + 30 % de détour.
  static double roadKm(
      double fromLat, double fromLng, double toLat, double toLng) {
    const r = 6371.0;
    final dLat = (toLat - fromLat) * math.pi / 180;
    final dLng = (toLng - fromLng) * math.pi / 180;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(fromLat * math.pi / 180) *
            math.cos(toLat * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(a)) * 1.3;
  }

  /// Temps d'arrivée estimé (minutes) en ville : ~25 km/h, détour compris.
  static int etaMinutes(double fromLat, double fromLng, double toLat, double toLng) {
    final km = roadKm(fromLat, fromLng, toLat, toLng);
    return math.max(1, (km / 25 * 60).round());
  }
}
