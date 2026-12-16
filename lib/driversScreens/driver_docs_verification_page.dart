import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/api_client.dart';
import '../services/driver_service.dart';
import '../theme/moovi_tokens.dart';
import '../widgets/moovi_scaffold.dart' show MooviBackButton;
import 'test/driver_theme.dart';
import 'test/offers_page.dart';

const _green = MooviColors2.success;
const _amber = Color(0xFFE07B00);
const _missing = Color(0xFFB2600A);
const _red = MooviColors2.danger;
const _peachCard = Color(0xFFFFE8D6);
const _peachIcon = Color(0xFFFFD8B8);

enum DocStatus { verified, pending, rejected, missing }

/// Les 5 pièces du dossier chauffeur, voiture, confort et moto.
/// [key] = type de document de l'API (`/api/drivers/me/documents/<type>`).
/// [legacyKeys] = anciens types (photos multiples) encore pris en compte pour
/// l'affichage du statut si l'API les renvoie.
enum DriverDoc {
  vehicle(
    'vehicle',
    'Photo du véhicule',
    Icons.directions_car_rounded,
    Icons.add_a_photo_outlined,
    true,
    ['front', 'left', 'right', 'back', 'interior'],
  ),
  plate('plate', "Plaque d'immatriculation", Icons.workspace_premium_outlined,
      Icons.camera_rounded, true, []),
  registration('registration', 'Carte grise', Icons.description_outlined,
      Icons.upload_file_rounded, false, []),
  license('license', 'Permis de conduire', Icons.badge_outlined,
      Icons.upload_file_rounded, false, []),
  idCard('id_card', "Carte d'identité", Icons.contact_mail_outlined,
      Icons.upload_file_rounded, false, []);

  const DriverDoc(this.key, this.title, this.icon, this.actionIcon,
      this.isPhoto, this.legacyKeys);

  final String key;
  final String title;
  final IconData icon;
  final IconData actionIcon;
  final bool isPhoto;
  final List<String> legacyKeys;

  String get actionLabel => isPhoto ? 'Ajouter une photo' : 'Importer document';
}

DocStatus _entryStatus(Object? entry) {
  if (entry is! Map) return DocStatus.missing;
  switch (entry['status']) {
    case 'verified':
    case 'approved':
      return DocStatus.verified;
    case 'rejected':
      return DocStatus.rejected;
    case 'missing':
    case null:
      return DocStatus.missing;
    default:
      return DocStatus.pending; // « pending » = envoyé, en attente
  }
}

/// `items` de `GET /api/drivers/me/documents` (ou d'un `documentsSummary`).
Map<String, dynamic> driverDocItems(Map<String, dynamic>? data) {
  final items = data?['items'];
  return items is Map ? Map<String, dynamic>.from(items) : const {};
}

/// Statut d'une pièce d'après `items`. Les statuts « verified » / « rejected »
/// sont posés par le back-office.
DocStatus driverDocStatus(DriverDoc doc, Map<String, dynamic> items) {
  final current = _entryStatus(items[doc.key]);
  if (current != DocStatus.missing) return current;

  // Compatibilité : anciennes photos multiples (front, left, ...).
  final legacy = doc.legacyKeys
      .map((k) => _entryStatus(items[k]))
      .where((s) => s != DocStatus.missing)
      .toList();
  if (legacy.isEmpty) return DocStatus.missing;
  if (legacy.contains(DocStatus.rejected)) return DocStatus.rejected;
  if (legacy.every((s) => s == DocStatus.verified)) return DocStatus.verified;
  return DocStatus.pending;
}

String? _rejectionReason(DriverDoc doc, Map<String, dynamic> items) {
  for (final key in [doc.key, ...doc.legacyKeys]) {
    final entry = items[key];
    if (entry is Map && entry['status'] == 'rejected') {
      final reason = entry['rejectionReason']?.toString().trim();
      return (reason == null || reason.isEmpty)
          ? 'Document refusé : merci de le renvoyer.'
          : reason;
    }
  }
  return null;
}

/// Choix appareil photo / galerie puis sélection de l'image d'une pièce.
/// Renvoie null si l'utilisateur annule (message affiché en cas d'erreur).
Future<XFile?> pickDriverDocumentImage(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.black12,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded, color: MooviColors2.orange),
              title: const Text('Prendre une photo'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: MooviColors2.orange),
              title: const Text('Choisir dans la galerie'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    ),
  );
  if (source == null || !context.mounted) return null;
  try {
    return await ImagePicker().pickImage(source: source, imageQuality: 80, maxWidth: 1600);
  } catch (e) {
    debugPrint('Sélection image impossible : $e');
    if (context.mounted) {
      showDriverSnack(context, "Impossible d'accéder à l'appareil photo ou à la galerie.",
          error: true);
    }
    return null;
  }
}

/// Envoie une pièce (`POST /api/drivers/me/documents/<type>`). Réponse :
/// `{document, documentsSummary, verificationStatus}`.
Future<Map<String, dynamic>> uploadDriverDocument(DriverDoc doc, XFile file) async {
  final name = file.name.toLowerCase();
  final ext = name.contains('.') ? name.split('.').last : '';
  final safeExt = const ['jpg', 'jpeg', 'png', 'webp'].contains(ext) ? ext : 'jpg';
  return DriverService.instance
      .uploadDocument(doc.key, await file.readAsBytes(), '${doc.key}.$safeExt');
}

/// Vérification chauffeur (maquettes 90 / 91) : envoi des 5 pièces puis
/// soumission du dossier. Le statut global (`verificationStatus` : pending |
/// approved | rejected) est décidé par l'équipe Moovi ; le mode chauffeur
/// n'est accessible qu'une fois le dossier approuvé.
class DriverVerificationPage extends StatefulWidget {
  const DriverVerificationPage({super.key});

  @override
  State<DriverVerificationPage> createState() => _DriverVerificationPageState();
}

class _DriverVerificationPageState extends State<DriverVerificationPage> {
  final Set<DriverDoc> _uploading = {};

  /// État du dossier (`GET /api/drivers/me/documents`), rechargé en temps
  /// réel et remplacé par les réponses d'envoi / de soumission.
  StreamSubscription<Map<String, dynamic>>? _documentsSub;
  Map<String, dynamic>? _documents;
  Object? _loadError;

  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _listenDocuments();
  }

  @override
  void dispose() {
    _documentsSub?.cancel();
    super.dispose();
  }

  /// (Ré)abonne le flux : une lecture lancée avant un envoi ne peut plus
  /// écraser l'état plus récent renvoyé par l'API.
  void _listenDocuments() {
    _documentsSub?.cancel();
    _documentsSub = DriverService.instance.streamDocuments().listen(
      (data) {
        if (mounted) {
          setState(() {
            _documents = data;
            _loadError = null;
          });
        }
      },
      onError: (Object e) {
        if (mounted) setState(() => _loadError = e);
      },
    );
  }

  /// Applique l'état du dossier renvoyé par l'API puis relance le flux.
  void _applyDocuments(Map<String, dynamic> data) {
    if (!mounted) return;
    setState(() {
      _documents = data;
      _loadError = null;
    });
    _listenDocuments();
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    showDriverSnack(context, msg, error: error);
  }

  void _reload() {
    setState(() => _loadError = null);
    _listenDocuments();
  }

  // ---------------------------------------------------------------------------
  // Envoi d'une pièce
  // ---------------------------------------------------------------------------

  Future<void> _upload(DriverDoc doc) async {
    if (_uploading.contains(doc)) return;
    final file = await pickDriverDocumentImage(context);
    if (file == null || !mounted) return;

    setState(() => _uploading.add(doc));
    try {
      final result = await uploadDriverDocument(doc, file);
      _snack('${doc.title} envoyé(e) pour vérification.');
      // Le serveur remet `submittedAt` à null : dossier à soumettre de nouveau.
      final summary = result['documentsSummary'];
      if (summary is Map) {
        _applyDocuments({
          ...?_documents,
          ...Map<String, dynamic>.from(summary),
          if (result['verificationStatus'] != null)
            'verificationStatus': result['verificationStatus'],
        });
      } else if (mounted) {
        _reload();
      }
    } catch (e) {
      debugPrint('Envoi ${doc.key} : $e');
      _snack("Échec de l'envoi : ${errorMessage(e)}", error: true);
    } finally {
      if (mounted) setState(() => _uploading.remove(doc));
    }
  }

  // ---------------------------------------------------------------------------
  // Soumission du dossier
  // ---------------------------------------------------------------------------

  /// Chaque pièce est transmise à l'API dès son envoi (statut « en attente ») :
  /// la soumission (`POST /api/drivers/me/documents/submit`) vérifie côté
  /// serveur que le dossier est complet, puis renseigne `submittedAt`.
  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final data = await DriverService.instance.submitDocuments();
      _applyDocuments(data);
      _snack('Dossier envoyé ! Il sera vérifié sous 24h.');
    } on ApiException catch (e) {
      if (e.code == 'DOCUMENTS_INCOMPLETE') {
        _snack(_incompleteMessage(e.details), error: true);
        if (mounted) _reload();
      } else {
        _snack("Impossible d'envoyer le dossier : ${errorMessage(e)}", error: true);
      }
    } catch (e) {
      _snack("Impossible d'envoyer le dossier : ${errorMessage(e)}", error: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// `DOCUMENTS_INCOMPLETE` : `details.missing` / `details.rejected` (types).
  static String _incompleteMessage(Map<String, dynamic>? details) {
    List<String> titles(Object? types) => [
          for (final t in types is List ? types : const [])
            DriverDoc.values.where((d) => d.key == t.toString()).firstOrNull?.title ??
                t.toString(),
        ];
    final missing = titles(details?['missing']);
    final rejected = titles(details?['rejected']);
    return [
      'Dossier incomplet.',
      if (missing.isNotEmpty) 'Manquant : ${missing.join(', ')}.',
      if (rejected.isNotEmpty) 'Refusé, à renvoyer : ${rejected.join(', ')}.',
    ].join(' ');
  }

  void _openDriverMode() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const OffersPage()),
    );
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final data = _documents;
    final error = _loadError;

    final Widget content;
    if (data != null) {
      content = _buildBody(data);
    } else if (error != null) {
      content = Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded, size: 40, color: MooviColors2.textGrey),
              const SizedBox(height: 10),
              Text(
                'Impossible de charger les documents.\n${errorMessage(error)}',
                textAlign: TextAlign.center,
                style: MooviText.body,
              ),
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: _reload,
                style: OutlinedButton.styleFrom(
                  foregroundColor: MooviColors2.action,
                  side: const BorderSide(color: MooviColors2.action),
                  shape: const StadiumBorder(),
                ),
                child: const Text('Réessayer'),
              ),
            ],
          ),
        ),
      );
    } else {
      content = const Center(child: CircularProgressIndicator(color: MooviColors2.action));
    }

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Navigator.of(context).canPop()
                    ? const MooviBackButton()
                    : const SizedBox(height: 34),
              ),
            ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(Map<String, dynamic> data) {
    final items = driverDocItems(data);

    final statuses = {for (final d in DriverDoc.values) d: driverDocStatus(d, items)};
    final done = statuses.values
        .where((s) => s == DocStatus.verified || s == DocStatus.pending)
        .length;
    final total = statuses.length;
    final anyRejected = statuses.values.contains(DocStatus.rejected);
    final complete = done == total && !anyRejected;

    final status = data['verificationStatus']?.toString();
    final approved = status == 'approved';
    // Dossier soumis côté serveur ; remis à null à chaque nouvel envoi.
    final submitted = data['submittedAt'] != null;

    final _Phase phase;
    if (approved) {
      phase = _Phase.approved;
    } else if (anyRejected || status == 'rejected') {
      phase = _Phase.rejected;
    } else if (submitted) {
      phase = _Phase.submitted;
    } else {
      phase = _Phase.collecting;
    }

    // Mise en page « vide » (maquette 90) tant qu'aucune pièce n'est envoyée.
    final emptyLayout = done == 0 && !anyRejected;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
            children: [
              const Text('Vérification Chauffeur', style: MooviText.title),
              const SizedBox(height: 6),
              Text(
                approved
                    ? 'Votre compte chauffeur est activé. Bonne route !'
                    : 'Veuillez compléter les informations pour activer votre compte chauffeur',
                style: MooviText.body.copyWith(fontSize: 16, height: 1.45),
              ),
              const SizedBox(height: 18),
              _ProgressCard(done: done, total: total, phase: phase),
              const SizedBox(height: 18),
              for (final doc in DriverDoc.values) ...[
                _DocCard(
                  doc: doc,
                  status: statuses[doc]!,
                  reason: _rejectionReason(doc, items),
                  expanded: emptyLayout || statuses[doc] == DocStatus.rejected,
                  uploading: _uploading.contains(doc),
                  onPressed: () => _upload(doc),
                ),
                const SizedBox(height: 14),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
          child: switch (phase) {
            _Phase.approved => OrangeButton(
                label: 'Accéder au mode chauffeur',
                trailingIcon: Icons.arrow_forward_rounded,
                color: MooviColors2.action,
                height: 60,
                onPressed: _openDriverMode,
              ),
            _Phase.submitted => const OrangeButton(
                label: 'En cours de validation · sous 24h',
                icon: Icons.hourglass_top_rounded,
                color: MooviColors2.action,
                height: 60,
                onPressed: null,
              ),
            _ => OrangeButton(
                label: 'Soumettre pour validation',
                trailingIcon: Icons.send_rounded,
                color: MooviColors2.action,
                height: 60,
                loading: _submitting,
                onPressed: complete ? _submit : null,
              ),
          },
        ),
      ],
    );
  }
}

enum _Phase { collecting, submitted, approved, rejected }

// -----------------------------------------------------------------------------
// Carte de progression
// -----------------------------------------------------------------------------

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({required this.done, required this.total, required this.phase});

  final int done;
  final int total;
  final _Phase phase;

  @override
  Widget build(BuildContext context) {
    final ratio = total == 0 ? 0.0 : done / total;

    final (IconData chipIcon, String chipText, Color chipBg, Color chipFg) = switch (phase) {
      _Phase.approved => (
          Icons.verified_rounded,
          'Compte chauffeur validé',
          const Color(0xFFD6F2E1),
          _green
        ),
      _Phase.submitted => (
          Icons.hourglass_top_rounded,
          'En cours de validation · sous 24h',
          MooviColors2.yellowChip,
          const Color(0xFF5C4A00)
        ),
      _Phase.rejected => (
          Icons.error_rounded,
          'Pièces refusées : renvoyez-les',
          MooviColors2.dangerSoft,
          _red
        ),
      _Phase.collecting => (
          Icons.verified_rounded,
          'Validation sous 24h',
          MooviColors2.yellowChip,
          const Color(0xFF5C4A00)
        ),
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _peachCard,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$done/$total documents complétés',
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w600,
                    color: MooviColors2.brown,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _peachIcon,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${(ratio * 100).round()}%',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: MooviColors2.brown,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, c) => Container(
              height: 10,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
              ),
              alignment: Alignment.centerLeft,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: c.maxWidth * ratio,
                decoration: BoxDecoration(
                  color: MooviColors2.action,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: chipBg,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(chipIcon, size: 15, color: chipFg),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(chipText,
                      style: TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600, color: chipFg)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Carte document
// -----------------------------------------------------------------------------

class _DocCard extends StatelessWidget {
  const _DocCard({
    required this.doc,
    required this.status,
    required this.expanded,
    required this.uploading,
    required this.onPressed,
    this.reason,
  });

  final DriverDoc doc;
  final DocStatus status;
  final String? reason;

  /// true = disposition de la maquette 90 (bouton pleine largeur sous le titre).
  final bool expanded;
  final bool uploading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final sent = status == DocStatus.verified || status == DocStatus.pending;

    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          doc.title,
          style: const TextStyle(
            fontSize: 17,
            height: 1.25,
            fontWeight: FontWeight.w600,
            color: MooviColors2.ink,
          ),
        ),
        const SizedBox(height: 4),
        _StatusLabel(status: status),
        if (reason != null && status == DocStatus.rejected) ...[
          const SizedBox(height: 4),
          Text(reason!, style: const TextStyle(fontSize: 12, height: 1.3, color: _red)),
        ],
      ],
    );

    final iconBox = Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        color: sent ? Colors.white : _peachIcon,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Icon(doc.icon,
          size: 24, color: sent ? MooviColors2.action : MooviColors2.brown),
    );

    if (expanded) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: _peachCard,
          borderRadius: BorderRadius.circular(26),
          border: status == DocStatus.rejected
              ? Border.all(color: _red.withValues(alpha: 0.5), width: 1.5)
              : null,
        ),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                iconBox,
                const SizedBox(width: 14),
                Expanded(child: title),
                const SizedBox(width: 8),
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: MooviColors2.action,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(doc.actionIcon, color: Colors.white, size: 22),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: TextButton(
                onPressed: uploading ? null : onPressed,
                style: TextButton.styleFrom(
                  backgroundColor: Colors.white,
                  disabledBackgroundColor: Colors.white,
                  foregroundColor: MooviColors2.action,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                child: _ButtonContent(
                  label: status == DocStatus.rejected ? 'Renvoyer le document' : doc.actionLabel,
                  uploading: uploading,
                  color: MooviColors2.action,
                  fontSize: 15,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Disposition compacte (maquette 91)
    final verified = status == DocStatus.verified;
    final missing = status == DocStatus.missing;

    final Color bg;
    final Color fg;
    if (verified) {
      bg = Colors.white.withValues(alpha: 0.55);
      fg = MooviColors2.brown.withValues(alpha: 0.45);
    } else if (missing) {
      bg = const Color(0xFFFF8A00);
      fg = Colors.white;
    } else {
      bg = Colors.white;
      fg = MooviColors2.ink;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: missing ? Colors.white : _peachCard,
        borderRadius: BorderRadius.circular(26),
        border: status == DocStatus.pending
            ? Border.all(color: _peachIcon, width: 1.5)
            : null,
      ),
      child: Row(
        children: [
          iconBox,
          const SizedBox(width: 14),
          Expanded(child: title),
          const SizedBox(width: 10),
          SizedBox(
            width: 128,
            height: 48,
            child: TextButton(
              // Une pièce vérifiée ne peut plus être remplacée.
              onPressed: verified || uploading ? null : onPressed,
              style: TextButton.styleFrom(
                backgroundColor: bg,
                disabledBackgroundColor: bg,
                foregroundColor: fg,
                elevation: missing ? 3 : 0,
                shadowColor: const Color(0x55FF8A00),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: _ButtonContent(
                label: doc.actionLabel,
                uploading: uploading,
                color: fg,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ButtonContent extends StatelessWidget {
  const _ButtonContent({
    required this.label,
    required this.uploading,
    required this.color,
    required this.fontSize,
  });

  final String label;
  final bool uploading;
  final Color color;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    if (uploading) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: color),
          ),
          const SizedBox(width: 8),
          Text('Envoi…',
              style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600, color: color)),
        ],
      );
    }
    return Text(
      label,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: fontSize,
        height: 1.2,
        fontWeight: FontWeight.w600,
        color: color,
      ),
    );
  }
}

class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.status});
  final DocStatus status;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color, String label) = switch (status) {
      DocStatus.verified => (Icons.check_circle_rounded, _green, 'VÉRIFIÉ'),
      DocStatus.pending => (Icons.schedule_rounded, _amber, 'EN ATTENTE'),
      DocStatus.rejected => (Icons.error_rounded, _red, 'REFUSÉ'),
      DocStatus.missing => (Icons.radio_button_checked_rounded, _missing, 'NON TÉLÉCHARGÉ'),
    };

    return Row(
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              letterSpacing: 0.4,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}
