// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/moovi_tokens.dart';
import 'car_infos.dart';
import 'moto_infos.dart';
import 'test/driver_theme.dart';

enum VehicleType { car, moto }

/// « Choisissez votre véhicule » (maquette 107) : voiture ou moto.
class ChooseVehiclePage extends StatefulWidget {
  const ChooseVehiclePage({super.key});

  @override
  State<ChooseVehiclePage> createState() => _ChooseVehiclePageState();
}

class _ChooseVehiclePageState extends State<ChooseVehiclePage> {
  VehicleType? _selected;

  void _open(VehicleType type) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => type == VehicleType.moto ? const Motoinfos() : const Carinfos(),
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
                    icon: Icons.directions_car_rounded,
                    title: 'Voiture',
                    subtitle: 'Transport de personnes',
                    selected: _selected == VehicleType.car,
                    onTap: () => setState(() => _selected = VehicleType.car),
                  ),
                  const SizedBox(height: 18),
                  _VehicleCard(
                    icon: Icons.two_wheeler_rounded,
                    title: 'Moto',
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
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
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
                decoration: BoxDecoration(
                  color: MooviColors2.chipGrey,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, size: 30, color: MooviColors2.orange),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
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
