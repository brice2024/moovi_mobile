// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../theme/moovi_countries.dart';
import '../../theme/moovi_tokens.dart';
import 'ride_style.dart';

/// Bouton retour rond orange-rouge posé sur la carte (maquettes 79 à 101).
class RoundBackButton extends StatelessWidget {
  const RoundBackButton({
    super.key,
    required this.onTap,
    this.loading = false,
    this.size = 40,
    this.tooltip = 'Retour',
  });

  final VoidCallback? onTap;
  final bool loading;
  final double size;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: MooviColors2.action,
        shape: const CircleBorder(),
        elevation: 4,
        shadowColor: MooviColors2.action.withValues(alpha: 0.45),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: loading ? null : onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: loading
                ? const Padding(
                    padding: EdgeInsets.all(11),
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : Icon(Icons.arrow_back_rounded,
                    color: Colors.white, size: size * 0.55),
          ),
        ),
      ),
    );
  }
}

/// Carte « ITINÉRAIRE » : départ → destination, durée, distance et barre
/// d'avancement du trajet (maquettes 81 à 87).
class ItineraryCard extends StatelessWidget {
  const ItineraryCard({
    super.key,
    required this.from,
    required this.to,
    required this.minutesText,
    required this.distanceText,
    this.progress,
  });

  final String from;
  final String to;
  final String minutesText;
  final String distanceText;

  /// Avancement du trajet de 0 à 1 (barre masquée si null).
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(MooviShape.radiusLarge),
        border: Border.all(color: MooviColors2.border),
        boxShadow: MooviShape.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ITINÉRAIRE',
                      style: TextStyle(
                        fontSize: 11,
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w500,
                        color: MooviColors2.brown.withValues(alpha: 0.8),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Flexible(child: _place(shortAddress(from))),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          child: Icon(Icons.arrow_forward_rounded,
                              size: 16, color: MooviColors2.brown),
                        ),
                        Flexible(child: _place(shortAddress(to))),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    minutesText,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: MooviColors2.brown,
                    ),
                  ),
                  if (distanceText.isNotEmpty)
                    Text(
                      distanceText,
                      style: const TextStyle(
                          fontSize: 11.5, color: MooviColors2.textGrey),
                    ),
                ],
              ),
            ],
          ),
          if (progress != null) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress!.clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: MooviColors2.peach,
                valueColor: const AlwaysStoppedAnimation(MooviColors2.accent),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _place(String text) => Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 16.5,
          fontWeight: FontWeight.w600,
          color: MooviColors2.brown,
        ),
      );
}

/// Photo du chauffeur (carré arrondi) avec le badge de niveau en bas à droite.
class DriverPhoto extends StatelessWidget {
  const DriverPhoto({
    super.key,
    required this.photoUrl,
    required this.badgeColor,
    required this.badgeIcon,
    this.badgeIconColor = Colors.white,
    this.size = 64,
  });

  final String? photoUrl;
  final Color badgeColor;
  final IconData badgeIcon;
  final Color badgeIconColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: MooviColors2.peach,
      child: Icon(Icons.person_rounded,
          size: size * 0.5, color: MooviColors2.soft),
    );
    final url = photoUrl;
    return SizedBox(
      width: size + 6,
      height: size + 6,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(size * 0.24),
              border: Border.all(color: MooviColors2.peachStrong, width: 2),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(size * 0.21),
              child: url != null && url.isNotEmpty
                  ? Image.network(
                      url,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => placeholder,
                    )
                  : placeholder,
            ),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: badgeColor,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
              child: Icon(badgeIcon, size: 13, color: badgeIconColor),
            ),
          ),
        ],
      ),
    );
  }
}

/// Montant en gros chiffres suivi de la monnaie en petit (« 2 500 FCFA »,
/// « 30 MAD »). [currency] : champ `currency` de la course, sinon monnaie
/// de l'utilisateur.
class MoneyText extends StatelessWidget {
  const MoneyText({
    super.key,
    required this.amount,
    this.currency,
    this.fontSize = 22,
    this.color = MooviColors2.brown,
    this.italic = false,
  });

  final num amount;
  final String? currency;
  final double fontSize;
  final Color color;
  final bool italic;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(children: [
        TextSpan(
          text: formatAmount(amount),
          style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w800),
        ),
        TextSpan(
          text: ' ${currencyLabel(currency)}',
          style: TextStyle(
            fontSize: fontSize * 0.55,
            fontWeight: FontWeight.w700,
          ),
        ),
      ]),
      maxLines: 1,
      style: TextStyle(
        color: color,
        fontStyle: italic ? FontStyle.italic : FontStyle.normal,
      ),
    );
  }
}

/// Pilule noire centrée qui indique l'état de la course ; devient un bouton
/// quand [onTap] est fourni (« Paiement »).
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    this.icon = Icons.airport_shuttle_outlined,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MooviColors2.navy,
      borderRadius: BorderRadius.circular(22),
      elevation: onTap == null ? 0 : 3,
      shadowColor: MooviColors2.navy.withValues(alpha: 0.4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: onTap == null ? 26 : 32, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 8),
                const Icon(Icons.arrow_forward_rounded,
                    color: Colors.white, size: 18),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Signale la taille de son enfant après chaque mise en page où elle
/// change (marges de la carte sous un panneau de hauteur variable).
class MeasureSize extends SingleChildRenderObjectWidget {
  const MeasureSize({super.key, required this.onChange, super.child});

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasureSize(onChange);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderMeasureSize).onChange = onChange;
  }
}

class _RenderMeasureSize extends RenderProxyBox {
  _RenderMeasureSize(this.onChange);

  ValueChanged<Size> onChange;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    final current = size;
    if (current == _last) return;
    _last = current;
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange(current));
  }
}
