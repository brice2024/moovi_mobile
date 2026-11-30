// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'car_infos.dart';

/// Informations de la moto (maquette 108, `POST /api/drivers/register`,
/// vehicleType moto). Les pièces sont suivies sur « Vérification Chauffeur ».
class Motoinfos extends StatelessWidget {
  const Motoinfos({super.key});

  @override
  Widget build(BuildContext context) {
    return const VehicleInfoForm(
      vehicleType: 'moto',
      title: 'Informations de la moto',
      brandHint: 'Ex : Yamaha',
      modelHint: 'Ex : Crypton',
      colorHint: 'Ex : Noir',
      plateHint: 'Ex : 1234-AB-01',
    );
  }
}
