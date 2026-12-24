// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import '../../functions.dart';
import '../../services/api_client.dart';
import '../../services/session.dart';
import '../../theme/moovi_countries.dart';
import '../../theme/moovi_tokens.dart';
import '../../userScreens/ride/vehicle_markers.dart' show RideTypeIcon;

// -----------------------------------------------------------------------------
// Composants communs de l'espace chauffeur et du wallet (maquettes 102-116) :
// fonds blancs, orange #FF7A00, pilules noires, petits libellés en police mono.
// -----------------------------------------------------------------------------

String? _lightMapStyle;

/// Style de carte clair (assets/map_style.json), chargé une seule fois.
Future<String?> loadLightMapStyle() async {
  try {
    return _lightMapStyle ??= await rootBundle.loadString('assets/map_style.json');
  } catch (_) {
    return null;
  }
}

/// Centre de carte par défaut (capitale du pays de l'utilisateur) tant que
/// la position GPS n'est pas connue.
LatLng defaultMapCenter() {
  final user = AppSession.instance.currentUser;
  final country = countryForCode(user?.raw['country']?.toString()) ??
      countryForPhone(user?.phoneNumber) ??
      kDefaultCountry;
  switch (country.iso3) {
    case 'TGO':
      return const LatLng(6.1319, 1.2228); // Lomé
    case 'GAB':
      return const LatLng(0.4162, 9.4673); // Libreville
    case 'SEN':
      return const LatLng(14.7167, -17.4677); // Dakar
    default:
      return const LatLng(33.5731, -7.5898); // Casablanca
  }
}

/// Petit libellé MAJUSCULE en police mono.
class MonoLabel extends StatelessWidget {
  const MonoLabel(
    this.text, {
    super.key,
    this.color = MooviColors2.textGrey,
    this.size = 10,
    this.weight = FontWeight.w600,
    this.maxLines,
    this.textAlign,
  });

  final String text;
  final Color color;
  final double size;
  final FontWeight weight;
  final int? maxLines;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => Text(
        text,
        maxLines: maxLines,
        textAlign: textAlign,
        overflow: maxLines == null ? null : TextOverflow.ellipsis,
        style: MooviText.mono(fontSize: size, fontWeight: weight, color: color),
      );
}

/// Pastille « EN LIGNE » / « HORS LIGNE » (bouton si [onTap]).
class OnlineChip extends StatelessWidget {
  const OnlineChip({super.key, this.online = true, this.busy = false, this.onTap});

  final bool online;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      toggled: online,
      label: online ? 'En ligne' : 'Hors ligne',
      child: GestureDetector(
        onTap: busy ? null : onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
          decoration: BoxDecoration(
            color: const Color(0xFFF7F7F8),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: MooviColors2.border),
            boxShadow: const [
              BoxShadow(color: Color(0x14000000), blurRadius: 10, offset: Offset(0, 3)),
            ],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: 22,
              height: 22,
              child: busy
                  ? const Padding(
                      padding: EdgeInsets.all(3),
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: MooviColors2.orange),
                    )
                  : Icon(
                      online ? Icons.verified_rounded : Icons.do_not_disturb_on_rounded,
                      size: 22,
                      color: online ? MooviColors2.success : MooviColors2.textGrey,
                    ),
            ),
            const SizedBox(width: 8),
            MonoLabel(
              online ? 'EN LIGNE' : 'HORS LIGNE',
              size: 10.5,
              weight: FontWeight.w700,
              color: MooviColors2.ink,
            ),
          ]),
        ),
      ),
    );
  }
}

/// Bouton rond orange (retour, actions de l'en-tête).
class RoundOrangeButton extends StatelessWidget {
  const RoundOrangeButton({
    super.key,
    required this.icon,
    this.onTap,
    this.size = 40,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: MooviColors2.orange,
      shape: const CircleBorder(),
      elevation: 3,
      shadowColor: const Color(0x55FF7A00),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, color: Colors.white, size: size * 0.5),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// Bouton rond gris clair (retour des pages blanches).
class RoundBackButton extends StatelessWidget {
  const RoundBackButton({super.key, this.onTap, this.color = MooviColors2.ink});

  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => Material(
        color: MooviColors2.chipGrey,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap ?? () => Navigator.of(context).maybePop(),
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(Icons.arrow_back_rounded, color: color, size: 21),
          ),
        ),
      );
}

/// Avatar rond orange de l'utilisateur connecté (photo ou silhouette).
class DriverAvatarButton extends StatelessWidget {
  const DriverAvatarButton({super.key, this.onTap, this.size = 40, this.photoUrl});

  final VoidCallback? onTap;
  final double size;

  /// Photo à afficher ; par défaut celle de la session.
  final String? photoUrl;

  @override
  Widget build(BuildContext context) {
    final url = photoUrl ?? AppSession.instance.currentUser?.photoUrl;
    final hasPhoto = url != null && url.isNotEmpty;
    return Semantics(
      button: onTap != null,
      label: 'Mon profil',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          padding: EdgeInsets.all(hasPhoto ? 2 : 0),
          decoration: const BoxDecoration(
            color: MooviColors2.orange,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(color: Color(0x40FF7A00), blurRadius: 8, offset: Offset(0, 3)),
            ],
          ),
          child: hasPhoto
              ? ClipOval(
                  child: Image.network(
                    url,
                    headers: ApiClient.instance.authHeaders,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Icon(Icons.person_outline_rounded,
                        color: Colors.white, size: size * 0.55),
                  ),
                )
              : Icon(Icons.person_outline_rounded,
                  color: Colors.white, size: size * 0.55),
        ),
      ),
    );
  }
}

/// Grand bouton orange plein.
class OrangeButton extends StatelessWidget {
  const OrangeButton({
    super.key,
    required this.label,
    this.icon,
    this.trailingIcon,
    this.onPressed,
    this.loading = false,
    this.color = MooviColors2.orange,
    this.height = 56,
  });

  final String label;
  final IconData? icon;
  final IconData? trailingIcon;
  final VoidCallback? onPressed;
  final bool loading;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        height: height,
        child: ElevatedButton(
          onPressed: loading ? null : onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: color,
            foregroundColor: Colors.white,
            disabledBackgroundColor: color.withValues(alpha: 0.35),
            disabledForegroundColor: Colors.white.withValues(alpha: 0.9),
            elevation: onPressed == null ? 0 : 4,
            shadowColor: color.withValues(alpha: 0.4),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          ),
          child: loading
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                )
              : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  if (icon != null) ...[Icon(icon, size: 21), const SizedBox(width: 10)],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MooviText.button.copyWith(fontSize: 16.5),
                    ),
                  ),
                  if (trailingIcon != null) ...[
                    const SizedBox(width: 10),
                    Icon(trailingIcon, size: 21),
                  ],
                ]),
        ),
      );
}

/// Bouton contour.
class OutlineBtn extends StatelessWidget {
  const OutlineBtn({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.borderColor = MooviColors2.border,
    this.textColor = MooviColors2.ink,
    this.height = 52,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color borderColor;
  final Color textColor;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        height: height,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            foregroundColor: textColor,
            backgroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            side: BorderSide(color: borderColor, width: 1.2),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: MooviText.family,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
            ),
          ]),
        ),
      );
}

/// Badge des courses planifiées : pilule noire « PRÉVUE LE 01/12 À 08:30 ».
class ScheduledBadge extends StatelessWidget {
  const ScheduledBadge(this.at, {super.key, this.compact = false});

  final DateTime at;
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 12, vertical: compact ? 4 : 6),
        decoration: BoxDecoration(
          color: MooviColors2.pill,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.event_rounded, size: compact ? 12 : 14, color: Colors.white),
          const SizedBox(width: 5),
          MonoLabel(
            scheduledBadgeLabel(at).toUpperCase(),
            size: compact ? 9 : 10,
            weight: FontWeight.w700,
            color: Colors.white,
          ),
        ]),
      );
}

/// Badge vert « COURSE SPONSORISÉE PAR MOOVI » (Moovi Free Ride : le
/// passager ne paie rien, Moovi verse tout le prix au chauffeur).
class SponsoredBadge extends StatelessWidget {
  const SponsoredBadge({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 12, vertical: compact ? 4 : 6),
        decoration: BoxDecoration(
          color: MooviColors2.success,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.card_giftcard_rounded, size: compact ? 12 : 14, color: Colors.white),
          const SizedBox(width: 5),
          MonoLabel(
            'COURSE SPONSORISÉE PAR MOOVI',
            size: compact ? 9 : 10,
            weight: FontWeight.w700,
            color: Colors.white,
          ),
        ]),
      );
}

/// Pastille grise « ID: 4892A ».
class IdTag extends StatelessWidget {
  const IdTag(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: MooviColors2.chipGrey,
          borderRadius: BorderRadius.circular(20),
        ),
        child: MonoLabel('ID: $id', size: 10, weight: FontWeight.w700, color: MooviColors2.ink),
      );
}

/// Puce orange « MOOvi : 45 FCFA » (estimation Moovi).
class MooviEstimateChip extends StatelessWidget {
  const MooviEstimateChip(this.amount,
      {super.key, this.currency, this.prefix = 'MOOvi : '});

  final num amount;

  /// Monnaie de la course (champ `currency` de l'API).
  final String? currency;
  final String prefix;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: MooviColors2.orange,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.lightbulb_rounded, size: 15, color: Colors.white),
          const SizedBox(width: 6),
          MonoLabel('$prefix${formatMoney(amount, currency: currency)}',
              size: 10.5, weight: FontWeight.w700, color: Colors.white),
        ]),
      );
}

/// Puce « VOITURE » / « CONFORT » / « MOTO » (Confort : voiture étoilée).
class VehicleTypeChip extends StatelessWidget {
  const VehicleTypeChip({super.key, required this.type});
  final RideType type;

  @override
  Widget build(BuildContext context) {
    final isMoto = type.isMoto;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isMoto ? MooviColors2.chipGrey : MooviColors2.peach,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        RideTypeIcon(type,
            size: 15, color: isMoto ? MooviColors2.ink : MooviColors2.orange),
        const SizedBox(width: 6),
        MonoLabel(type.label.toUpperCase(),
            size: 10, weight: FontWeight.w700, color: MooviColors2.orange),
      ]),
    );
  }
}

/// Trait vertical pointillé (liaison départ → destination).
class DashedVLine extends StatelessWidget {
  const DashedVLine({super.key, this.color = const Color(0xFFC9CDD2)});
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _DashPainter(color), child: const SizedBox(width: 2));
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final x = size.width / 2;
    var y = 0.0;
    while (y < size.height) {
      canvas.drawLine(Offset(x, y), Offset(x, (y + 3).clamp(0, size.height)), paint);
      y += 6;
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

/// Départ (point orange) / Destination (point noir) reliés en pointillés.
class RouteLine extends StatelessWidget {
  const RouteLine({
    super.key,
    required this.from,
    required this.to,
    this.addressSize = 16,
    this.startColor = MooviColors2.orange,
  });

  final String from;
  final String to;
  final double addressSize;
  final Color startColor;

  @override
  Widget build(BuildContext context) {
    Widget dot(Color c) => Container(
          width: 11,
          height: 11,
          margin: const EdgeInsets.only(top: 3),
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        );
    Widget texts(String label, String value) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MonoLabel(label, size: 9.5, weight: FontWeight.w700, color: MooviColors2.ink),
            const SizedBox(height: 4),
            Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: MooviText.family,
                fontSize: addressSize,
                height: 1.25,
                fontWeight: FontWeight.w500,
                color: MooviColors2.ink,
              ),
            ),
          ],
        );

    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 14,
          child: Column(children: [
            dot(startColor),
            const Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: DashedVLine(),
              ),
            ),
            dot(MooviColors2.ink),
            const SizedBox(height: 18),
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            texts('DÉPART', from),
            const SizedBox(height: 16),
            texts('DESTINATION', to),
          ]),
        ),
      ]),
    );
  }
}

/// Carte blanche arrondie à ombre douce, réutilisée par l'espace chauffeur.
class WhiteCard extends StatelessWidget {
  const WhiteCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.radius = 22,
    this.border = true,
    this.color = Colors.white,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool border;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(radius),
          border: border ? Border.all(color: const Color(0xFFF0F1F3)) : null,
          boxShadow: MooviShape.softShadow,
        ),
        child: child,
      );
}

/// Snack d'erreur rouge / d'information.
void showDriverSnack(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: error ? MooviColors2.danger : MooviColors2.ink,
      behavior: SnackBarBehavior.floating,
    ));
}
