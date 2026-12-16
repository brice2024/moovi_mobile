// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../functions.dart';
import '../../theme/moovi_countries.dart';
import '../../theme/moovi_tokens.dart';
import '../wallet/moovi_format.dart';
import 'driver_theme.dart';
import 'ride_offer.dart';

/// « Négocier le prix » (maquette 104) : feuille ouverte depuis le détail
/// d'une course à prix client. Renvoie le prix proposé (ou null).
class NegotiatePriceSheet extends StatefulWidget {
  final RideOffer offer;

  const NegotiatePriceSheet({super.key, required this.offer});

  @override
  State<NegotiatePriceSheet> createState() => _NegotiatePriceSheetState();
}

class _NegotiatePriceSheetState extends State<NegotiatePriceSheet> {
  late final TextEditingController _ctrl;
  int? _lastStep;
  String? _error;

  RideOffer get offer => widget.offer;

  /// Pas d'augmentation rapide selon la monnaie de la course (table des
  /// pays Moovi : dirham = petits montants).
  List<int> get _steps => priceStepsFor(offer.currency);

  /// « Maximum : 3 250 FCFA (130 % de l'estimation) », pourcentage calculé
  /// à partir des montants de l'API (absent si incalculable).
  String _maxLabel(int max) {
    final percent = boundPercentLabel(max, offer.estimatedPrice);
    return 'Maximum : ${offer.money(max)}'
        '${percent == null ? '' : ' ($percent de l\'estimation)'}';
  }

  @override
  void initState() {
    super.initState();
    // Pré-rempli avec l'estimation Moovi (plafonnée au maximum autorisé).
    final max = offer.maxOfferPrice;
    final start = max != null && offer.mooviPrice > max ? max : offer.mooviPrice;
    _ctrl = TextEditingController(text: '$start');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  int? get _max => offer.maxOfferPrice;

  void _add(int v) {
    var next = (int.tryParse(_ctrl.text) ?? offer.mooviPrice) + v;
    final max = _max;
    if (max != null && next > max) next = max;
    setState(() {
      _lastStep = v;
      _error = null;
    });
    _ctrl.value = TextEditingValue(
      text: '$next',
      selection: TextSelection.collapsed(offset: '$next'.length),
    );
  }

  void _submitPrice() {
    final price = int.tryParse(_ctrl.text);
    final max = _max;
    final min = offer.minPrice;
    String? error;
    if (price == null || price <= 0) {
      error = 'Veuillez saisir un prix valide (${offer.currencyText}).';
    } else if (price == offer.price) {
      // Le prix du passager est toujours accepté, même au-delà du plafond :
      // le maximum ne limite que les contre-propositions.
    } else if (max != null && price > max) {
      error = 'Prix trop élevé : maximum ${offer.money(max)}.';
    } else if (min != null && price < min) {
      error = 'Prix trop bas : minimum ${offer.money(min)}.';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, price);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final safe = MediaQuery.of(context).padding.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + safe),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 42,
              height: 5,
              decoration: BoxDecoration(
                color: MooviColors2.border,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 10),
            Row(children: [
              IconButton(
                tooltip: 'Retour',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_rounded, color: MooviColors2.ink),
              ),
              const Expanded(
                child: Text('Négocier le prix',
                    style: TextStyle(
                        fontFamily: MooviText.family,
                        fontSize: 21,
                        fontWeight: FontWeight.w500,
                        color: MooviColors2.ink)),
              ),
              IdTag(offer.shortId),
            ]),
            const SizedBox(height: 16),
            IntrinsicHeight(
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const MonoLabel('OFFRE\nCLIENT',
                        size: 10.5, weight: FontWeight.w700, color: MooviColors2.orange),
                    const SizedBox(height: 4),
                    Text(offer.money(offer.price),
                        style: const TextStyle(fontSize: 17, color: MooviColors2.ink)),
                  ]),
                ),
                const VerticalDivider(width: 24, color: MooviColors2.border),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    const MonoLabel('ESTIMATION MOOVI',
                        size: 10.5, weight: FontWeight.w700, color: MooviColors2.brown),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: MooviColors2.peach,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: MooviColors2.orange),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.lightbulb_rounded,
                            size: 15, color: MooviColors2.orange),
                        const SizedBox(width: 4),
                        Text(offer.money(offer.mooviPrice),
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: MooviColors2.orange)),
                      ]),
                    ),
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F6F7),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(children: [
                Text(offer.currencyText,
                    style: const TextStyle(
                        fontFamily: MooviText.family,
                        fontSize: 24,
                        fontWeight: FontWeight.w500,
                        color: MooviColors2.action)),
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(7),
                    ],
                    onChanged: (_) => setState(() {
                      _lastStep = null;
                      _error = null;
                    }),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: MooviText.family,
                      fontSize: 44,
                      fontWeight: FontWeight.w300,
                      color: MooviColors2.ink,
                    ),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
                const SizedBox(width: 40),
              ]),
            ),
            const SizedBox(height: 8),
            const MonoLabel('VOTRE PRIX', size: 10.5, weight: FontWeight.w700, color: MooviColors2.ink),
            if (_max != null) ...[
              const SizedBox(height: 8),
              Text(
                _maxLabel(_max!),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12.5, color: MooviColors2.textGrey),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600, color: MooviColors2.danger)),
            ],
            const SizedBox(height: 16),
            Row(children: [
              for (var i = 0; i < _steps.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: _stepChip(_steps[i])),
              ],
            ]),
            const SizedBox(height: 18),
            OrangeButton(
              label: 'Envoyer la proposition',
              trailingIcon: Icons.send_rounded,
              onPressed: _submitPrice,
            ),
            const SizedBox(height: 10),
            OutlineBtn(
              label: 'Annuler',
              borderColor: const Color(0xFFE0C8B8),
              textColor: MooviColors2.brown,
              onPressed: () => Navigator.pop(context),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _stepChip(int v) {
    final selected = _lastStep == v;
    final max = _max;
    final current = int.tryParse(_ctrl.text) ?? offer.mooviPrice;
    final disabled = max != null && current >= max;
    return Material(
      color: MooviColors2.chipGrey,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: disabled ? null : () => _add(v),
        child: SizedBox(
          height: 54,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text('+${formatNumber(v)} ${offer.currencyText}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: disabled
                          ? MooviColors2.textGrey
                          : selected
                              ? MooviColors2.action
                              : MooviColors2.orange,
                    )),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
