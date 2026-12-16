// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../functions.dart' show RideType;
import '../theme/moovi_tokens.dart';
import '../userScreens/ride/vehicle_markers.dart' show RideTypeIcon;
import 'car_infos.dart';
import 'moto_infos.dart';
import 'test/driver_theme.dart';

/// Type de véhicule du chauffeur (`vehicleType` de l'API : `voiture`,
/// `confort` ou `moto`).
enum VehicleType {
  car(RideType.voiture),
  confort(RideType.confort),
  moto(RideType.moto);

  const VehicleType(this.rideType);

  /// Catégorie correspondante (libellé, icône).
  final RideType rideType;

  /// Valeur envoyée à l'API (`vehicleType`).
  String get apiValue => rideType.apiValue;

  /// Type lu depuis l'API, null si la valeur est absente ou inconnue.
  static VehicleType? fromApi(Object? value) {
    final type = RideType.tryParse(value);
    if (type == null) return null;
    return values.firstWhere((v) => v.rideType == type);
  }
}

/// « Choisissez votre véhicule » (maquette 107) : voiture, confort ou moto.
/// [initial] : véhicule actuel, présélectionné lors d'un changement de
/// véhicule.
class ChooseVehiclePage extends StatefulWidget {
  const ChooseVehiclePage({super.key, this.initial});

  final VehicleType? initial;

  @override
  State<ChooseVehiclePage> createState() => _ChooseVehiclePageState();
}

class _ChooseVehiclePageState extends State<ChooseVehiclePage> {
  late VehicleType? _selected = widget.initial;

  void _open(VehicleType type) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => switch (type) {
          VehicleType.car => const Carinfos(),
          VehicleType.confort => const Confortinfos(),
          VehicleType.moto => const Motoinfos(),
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
                children: [
                  const Align(alignment: Alignment.centerLeft, child: RoundBackButton()),
                  const SizedBox(height: 28),
                  const Text('Choisissez votre véhicule',
                      style: TextStyle(
                        fontFamily: MooviText.family,
                        fontSize: 30,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: MooviColors2.action,
                      )),
                  const SizedBox(height: 8),
                  const Text(
                    'Sélectionnez le véhicule que vous utiliserez pour effectuer vos courses.',
                    style: TextStyle(fontSize: 15, height: 1.45, color: MooviColors2.brown),
                  ),
                  const SizedBox(height: 44),
                  _VehicleCard(
                    type: VehicleType.car,
                    subtitle: 'Transport de personnes',
                    selected: _selected == VehicleType.car,
                    onTap: () => setState(() => _selected = VehicleType.car),
                  ),
                  const SizedBox(height: 18),
                  _VehicleCard(
                    type: VehicleType.confort,
                    subtitle: 'Véhicule haut de gamme, plus d\'espace',
                    selected: _selected == VehicleType.confort,
                    onTap: () => setState(() => _selected = VehicleType.confort),
                  ),
                  const SizedBox(height: 18),
                  _VehicleCard(
                    type: VehicleType.moto,
                    subtitle: 'Transport léger ou livraison',
                    selected: _selected == VehicleType.moto,
                    onTap: () => setState(() => _selected = VehicleType.moto),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
              child: OrangeButton(
                label: 'CONTINUER',
                trailingIcon: Icons.arrow_forward_rounded,
                height: 58,
                onPressed: _selected == null ? null : () => _open(_selected!),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VehicleCard extends StatelessWidget {
  const _VehicleCard({
    required this.type,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final VehicleType type;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.fromLTRB(22, 26, 18, 26),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFFFF8F2) : Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: selected ? MooviColors2.orange : MooviColors2.border,
              width: selected ? 2 : 1.5,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: MooviColors2.chipGrey,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: RideTypeIcon(type.rideType, size: 30, color: MooviColors2.orange),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(type.rideType.label,
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w500,
                          color: MooviColors2.ink,
                        )),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: const TextStyle(
                            fontSize: 14.5, height: 1.35, color: MooviColors2.orange)),
                  ],
                ),
              ),
              Icon(
                selected ? Icons.check_circle_rounded : Icons.chevron_right_rounded,
                size: selected ? 24 : 22,
                color: selected ? MooviColors2.orange : const Color(0xFFB8BCC2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
