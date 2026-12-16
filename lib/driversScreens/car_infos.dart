import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../functions.dart' show RideType;
import '../services/api_client.dart';
import '../services/driver_presence.dart';
import '../services/driver_service.dart';
import '../theme/moovi_tokens.dart';
import 'driver_docs_verification_page.dart';
import 'test/driver_theme.dart';

/// Informations de la voiture (maquette 109).
class Carinfos extends StatelessWidget {
  const Carinfos({super.key});

  @override
  Widget build(BuildContext context) {
    return const VehicleInfoForm(
      vehicleType: 'voiture',
      title: 'Informations du véhicule',
      brandHint: 'Ex : Toyota',
      modelHint: 'Ex : Corolla',
      colorHint: 'Ex : Gris métallisé',
      plateHint: 'Ex : AB-123-CD',
    );
  }
}

/// Informations du véhicule Confort : même formulaire que la voiture,
/// enregistré avec `vehicleType: "confort"`.
class Confortinfos extends StatelessWidget {
  const Confortinfos({super.key});

  @override
  Widget build(BuildContext context) {
    return const VehicleInfoForm(
      vehicleType: 'confort',
      title: 'Informations du véhicule Confort',
      subtitle: 'Renseignez les informations de votre véhicule haut de gamme '
          'pour commencer à rouler.',
      brandHint: 'Ex : Toyota',
      modelHint: 'Ex : RAV4',
      colorHint: 'Ex : Noir',
      plateHint: 'Ex : AB-123-CD',
    );
  }
}

/// Formulaire véhicule commun voiture / confort / moto (maquettes 108 / 109) :
/// marque, modèle, couleur et plaque, enregistrés par
/// `POST /api/drivers/register` (inscription ou changement de véhicule),
/// puis permis et carte grise envoyés directement
/// (`POST /api/drivers/me/documents/<type>`). Les 5 pièces sont ensuite
/// suivies sur l'écran « Vérification Chauffeur ».
class VehicleInfoForm extends StatefulWidget {
  const VehicleInfoForm({
    super.key,
    required this.vehicleType,
    required this.title,
    required this.brandHint,
    required this.modelHint,
    required this.colorHint,
    required this.plateHint,
    this.subtitle =
        'Renseignez les informations de votre véhicule pour commencer à rouler.',
  });

  /// Type de véhicule de l'API : 'voiture', 'confort' ou 'moto'.
  final String vehicleType;
  final String title;
  final String subtitle;
  final String brandHint;
  final String modelHint;
  final String colorHint;
  final String plateHint;

  @override
  State<VehicleInfoForm> createState() => _VehicleInfoFormState();
}

/// Pièces demandées sur cet écran (les autres sont sur la vérification).
const _formDocs = [
  (DriverDoc.license, 'Recto / Verso', Icons.description_rounded),
  (DriverDoc.registration, 'Certificat définitif', Icons.badge_rounded),
];

class _VehicleInfoFormState extends State<VehicleInfoForm> {
  final _formKey = GlobalKey<FormState>();
  final _brandCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _colorCtrl = TextEditingController();
  final _plateCtrl = TextEditingController();

  bool _saving = false;
  final Set<DriverDoc> _uploading = {};

  /// Véhicule déjà enregistré côté API (évite un nouvel appel inutile).
  String? _registered;

  /// Le chauffeur avait déjà un véhicule : l'envoi est un changement de
  /// véhicule (l'API le met hors ligne et repasse le dossier en validation).
  bool _hadVehicle = false;

  /// `items` du dossier (statut des pièces déjà envoyées).
  Map<String, dynamic> _items = const {};

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  /// Pré-remplit le formulaire avec le véhicule déjà enregistré s'il est du
  /// même type, ou d'un type voisin (voiture ↔ confort : même voiture qui
  /// change de catégorie), et charge l'état des pièces.
  Future<void> _prefill() async {
    try {
      final driver = DriverService.instance.cachedDriver ??
          await DriverService.instance.getMyDriver();
      if (driver == null || !mounted) return;
      _hadVehicle = true;
      final v = driver['vehicle'];
      final current = RideType.tryParse(driver['vehicleType']);
      final wanted = RideType.fromApi(widget.vehicleType);
      final sameType = current == wanted;
      final sameFamily =
          current != null && current.isMoto == wanted.isMoto;
      if (sameFamily && v is Map) {
        void fill(TextEditingController c, Object? value) {
          if (c.text.isEmpty && value is String) c.text = value;
        }

        fill(_brandCtrl, v['brand']);
        fill(_modelCtrl, v['model']);
        fill(_colorCtrl, v['color']);
        fill(_plateCtrl, v['plate'] ?? driver['plate']);
        // Autre catégorie (ex. voiture → confort) : l'envoi reste à faire.
        if (sameType) _registered = _signature();
      }
      final docs = await DriverService.instance.getDocuments();
      if (mounted) setState(() => _items = driverDocItems(docs));
    } catch (_) {
      // Pas bloquant : le formulaire reste vide.
    }
  }

  @override
  void dispose() {
    _brandCtrl.dispose();
    _modelCtrl.dispose();
    _colorCtrl.dispose();
    _plateCtrl.dispose();
    super.dispose();
  }

  String _signature() => [
        widget.vehicleType,
        _brandCtrl.text.trim(),
        _modelCtrl.text.trim(),
        _colorCtrl.text.trim(),
        _plateCtrl.text.trim().toUpperCase(),
      ].join('|');

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    showDriverSnack(context, msg, error: error);
  }

  /// Valide le formulaire et enregistre le véhicule (crée le profil
  /// chauffeur, nécessaire avant tout envoi de pièce).
  Future<bool> _ensureRegistered() async {
    if (!(_formKey.currentState?.validate() ?? false)) return false;
    final signature = _signature();
    if (_registered == signature) return true;
    try {
      await DriverService.instance.registerVehicle(
        vehicleType: widget.vehicleType,
        brand: _brandCtrl.text.trim(),
        model: _modelCtrl.text.trim(),
        color: _colorCtrl.text.trim(),
        plate: _plateCtrl.text.trim().toUpperCase(),
      );
      _registered = signature;
      // Changement de véhicule : l'API a mis le chauffeur hors ligne,
      // l'interrupteur et le partage de position suivent.
      if (_hadVehicle) unawaited(DriverPresence.instance.syncFromServer());
      return true;
    } catch (e) {
      _snack("Impossible d'enregistrer le véhicule : ${errorMessage(e)}", error: true);
      return false;
    }
  }

  Future<void> _add(DriverDoc doc) async {
    FocusScope.of(context).unfocus();
    if (_uploading.contains(doc)) return;
    if (!(_formKey.currentState?.validate() ?? false)) {
      _snack("Renseignez d'abord les informations du véhicule.");
      return;
    }
    final file = await pickDriverDocumentImage(context);
    if (file == null || !mounted) return;
    setState(() => _uploading.add(doc));
    try {
      if (!await _ensureRegistered()) return;
      final result = await uploadDriverDocument(doc, file);
      final summary = result['documentsSummary'];
      if (mounted) {
        setState(() {
          if (summary is Map) {
            _items = driverDocItems(Map<String, dynamic>.from(summary));
          } else {
            _items = {..._items, doc.key: {'status': 'pending'}};
          }
        });
      }
      _snack('${doc.title} envoyé(e) pour vérification.');
    } catch (e) {
      _snack("Échec de l'envoi : ${errorMessage(e)}", error: true);
    } finally {
      if (mounted) setState(() => _uploading.remove(doc));
    }
  }

  Future<void> _onContinue() async {
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    final ok = await _ensureRegistered();
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const DriverVerificationPage()),
    );
  }

  String? _required(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Champ obligatoire' : null;

  @override
  Widget build(BuildContext context) {
    final toProvide = _formDocs.where((d) {
      final s = driverDocStatus(d.$1, _items);
      return s == DocStatus.missing || s == DocStatus.rejected;
    }).length;

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    const Align(alignment: Alignment.centerLeft, child: RoundBackButton()),
                    const SizedBox(height: 14),
                    Text(widget.title,
                        style: const TextStyle(
                          fontFamily: MooviText.family,
                          fontSize: 25,
                          fontWeight: FontWeight.w700,
                          color: MooviColors2.ink,
                        )),
                    const SizedBox(height: 4),
                    Text(widget.subtitle,
                        style: const TextStyle(
                            fontSize: 15, height: 1.45, color: MooviColors2.textGrey)),
                    const SizedBox(height: 18),
                    _LabeledField(
                      label: 'MARQUE',
                      hint: widget.brandHint,
                      controller: _brandCtrl,
                      validator: _required,
                      maxLength: 80,
                      textCapitalization: TextCapitalization.words,
                    ),
                    _LabeledField(
                      label: 'MODÈLE',
                      hint: widget.modelHint,
                      controller: _modelCtrl,
                      validator: _required,
                      maxLength: 80,
                      textCapitalization: TextCapitalization.words,
                    ),
                    _LabeledField(
                      label: 'COULEUR',
                      hint: widget.colorHint,
                      controller: _colorCtrl,
                      validator: _required,
                      maxLength: 50,
                      textCapitalization: TextCapitalization.sentences,
                    ),
                    _LabeledField(
                      label: "PLAQUE D'IMMATRICULATION",
                      hint: widget.plateHint,
                      controller: _plateCtrl,
                      validator: _required,
                      maxLength: 32,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9\- ]')),
                      ],
                      textInputAction: TextInputAction.done,
                    ),
                    const SizedBox(height: 6),
                    Row(children: [
                      const Expanded(
                        child: Text('Documents requis',
                            style: TextStyle(fontSize: 18, color: MooviColors2.ink)),
                      ),
                      MonoLabel(
                        toProvide == 0 ? 'Fournis ✓' : '$toProvide à fournir',
                        size: 11,
                        weight: FontWeight.w700,
                        color: toProvide == 0 ? MooviColors2.success : MooviColors2.orange,
                      ),
                    ]),
                    const SizedBox(height: 10),
                    for (final (doc, subtitle, icon) in _formDocs) ...[
                      _DocRow(
                        title: doc.title,
                        subtitle: subtitle,
                        icon: icon,
                        status: driverDocStatus(doc, _items),
                        uploading: _uploading.contains(doc),
                        onAdd: () => _add(doc),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
              child: OrangeButton(
                label: 'CONTINUER',
                trailingIcon: Icons.arrow_forward_rounded,
                height: 58,
                loading: _saving,
                onPressed: _onContinue,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DocRow extends StatelessWidget {
  const _DocRow({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.status,
    required this.uploading,
    required this.onAdd,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final DocStatus status;
  final bool uploading;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final (String? state, Color stateColor) = switch (status) {
      DocStatus.verified => ('VÉRIFIÉ', MooviColors2.success),
      DocStatus.pending => ('ENVOYÉ • EN ATTENTE', const Color(0xFFE07B00)),
      DocStatus.rejected => ('REFUSÉ • À RENVOYER', MooviColors2.danger),
      DocStatus.missing => (null, MooviColors2.textGrey),
    };
    final verified = status == DocStatus.verified;

    return WhiteCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
      radius: 18,
      child: Row(children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: MooviColors2.peach,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: MooviColors2.orange, size: 24),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            if (state != null)
              MonoLabel(state, size: 9.5, weight: FontWeight.w700, color: stateColor)
            else
              Text(subtitle,
                  style: const TextStyle(fontSize: 12.5, color: MooviColors2.brown)),
          ]),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 38,
          child: OutlinedButton(
            onPressed: uploading || verified ? null : onAdd,
            style: OutlinedButton.styleFrom(
              foregroundColor: MooviColors2.orange,
              side: BorderSide(
                  color: verified ? MooviColors2.border : MooviColors2.orange, width: 1.2),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: uploading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: MooviColors2.orange),
                  )
                : MonoLabel(
                    verified
                        ? 'OK'
                        : status == DocStatus.missing
                            ? 'AJOUTER'
                            : 'REMPLACER',
                    size: 10.5,
                    weight: FontWeight.w700,
                    color: verified ? MooviColors2.textGrey : MooviColors2.orange,
                  ),
          ),
        ),
      ]),
    );
  }
}

class _LabeledField extends StatelessWidget {
  const _LabeledField({
    required this.label,
    required this.hint,
    required this.controller,
    this.validator,
    this.maxLength,
    this.textCapitalization = TextCapitalization.none,
    this.inputFormatters,
    this.textInputAction = TextInputAction.next,
  });

  final String label;
  final String hint;
  final TextEditingController controller;
  final FormFieldValidator<String>? validator;
  final int? maxLength;
  final TextCapitalization textCapitalization;
  final List<TextInputFormatter>? inputFormatters;
  final TextInputAction textInputAction;

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide(color: color, width: width),
        );

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MonoLabel(label, size: 11, weight: FontWeight.w700, color: MooviColors2.brown),
          const SizedBox(height: 8),
          TextFormField(
            controller: controller,
            validator: validator,
            textCapitalization: textCapitalization,
            textInputAction: textInputAction,
            inputFormatters: [
              if (maxLength != null) LengthLimitingTextInputFormatter(maxLength),
              ...?inputFormatters,
            ],
            style: const TextStyle(fontSize: 16, color: MooviColors2.ink),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: const TextStyle(fontSize: 16, color: Color(0xFFBFC3C8)),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 17),
              border: border(MooviColors2.peachStrong),
              enabledBorder: border(MooviColors2.peachStrong),
              focusedBorder: border(MooviColors2.orange, 1.5),
              errorBorder: border(MooviColors2.danger),
              focusedErrorBorder: border(MooviColors2.danger, 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
