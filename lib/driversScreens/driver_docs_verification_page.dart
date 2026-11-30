import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moovi/widgets/moovi_scaffold.dart';

import '../services/api_client.dart';
import '../services/driver_service.dart';
import 'test/offers_page.dart';

const _ink = Color(0xFF3A2208);
const _green = Color(0xFF1FA45B);
const _amber = Color(0xFFE07B00);
const _salmon = Color(0xFFD9826B);
const _red = Color(0xFFC62828);

enum DocStatus { verified, pending, rejected, missing }

/// Les 5 pièces du dossier chauffeur (maquettes 18-19), voiture et moto.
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

/// Statut d'une pièce d'après `items` (`GET /api/drivers/me/documents`).
/// Les statuts « verified » / « rejected » sont posés par le back-office.
DocStatus _statusFor(DriverDoc doc, Map<String, dynamic> items) {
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

/// Vérification chauffeur : envoi des 5 pièces puis soumission du dossier.
/// Le statut global (`verificationStatus` : pending | approved | rejected)
/// est décidé par l'équipe Moovi ; le mode chauffeur n'est accessible
/// qu'une fois le dossier approuvé.
class DriverVerificationPage extends StatefulWidget {
  const DriverVerificationPage({super.key});

  @override
  State<DriverVerificationPage> createState() => _DriverVerificationPageState();
}

class _DriverVerificationPageState extends State<DriverVerificationPage> {
  final _picker = ImagePicker();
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
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: error ? _red : null,
      ));
  }

  void _reload() {
    setState(() => _loadError = null);
    _listenDocuments();
  }

  // ---------------------------------------------------------------------------
  // Envoi d'une pièce
  // ---------------------------------------------------------------------------

  Future<ImageSource?> _chooseSource() {
    return showModalBottomSheet<ImageSource>(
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
                leading: const Icon(Icons.photo_camera_rounded,
                    color: MooviGradient.end),
                title: const Text('Prendre une photo'),
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_rounded,
                    color: MooviGradient.end),
                title: const Text('Choisir dans la galerie'),
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _upload(DriverDoc doc) async {
    if (_uploading.contains(doc)) return;

    final source = await _chooseSource();
    if (source == null || !mounted) return;

    XFile? file;
    try {
      file = await _picker.pickImage(
        source: source,
        imageQuality: 80,
        maxWidth: 1600,
      );
    } catch (e) {
      debugPrint('Sélection image impossible : $e');
      _snack("Impossible d'accéder à l'appareil photo ou à la galerie.",
          error: true);
      return;
    }
    if (file == null || !mounted) return;

    setState(() => _uploading.add(doc));
    try {
      final name = file.name.toLowerCase();
      final ext = name.contains('.') ? name.split('.').last : '';
      final safeExt =
          const ['jpg', 'jpeg', 'png', 'webp'].contains(ext) ? ext : 'jpg';
      final result = await DriverService.instance.uploadDocument(
        doc.key,
        await file.readAsBytes(),
        '${doc.key}.$safeExt',
      );
      _snack('${doc.title} envoyé(e) pour vérification.');
      // Réponse : {document, documentsSummary, verificationStatus}. Le serveur
      // remet `submittedAt` à null : le dossier est à soumettre de nouveau.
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
        _snack("Impossible d'envoyer le dossier : ${errorMessage(e)}",
            error: true);
      }
    } catch (e) {
      _snack("Impossible d'envoyer le dossier : ${errorMessage(e)}",
          error: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// `DOCUMENTS_INCOMPLETE` : `details.missing` / `details.rejected` (types).
  static String _incompleteMessage(Map<String, dynamic>? details) {
    List<String> titles(Object? types) => [
          for (final t in types is List ? types : const [])
            DriverDoc.values
                    .where((d) => d.key == t.toString())
                    .firstOrNull
                    ?.title ??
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

  static Map<String, dynamic> _itemsOf(Map<String, dynamic> data) {
    final items = data['items'];
    return items is Map ? Map<String, dynamic>.from(items) : const {};
  }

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
              Text(
                'Impossible de charger les documents.\n${errorMessage(error)}',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: _reload,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white),
                  shape: const StadiumBorder(),
                ),
                child: const Text('Réessayer'),
              ),
            ],
          ),
        ),
      );
    } else {
      content = const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    return Scaffold(
      backgroundColor: MooviGradient.start,
      body: MooviGradientBackground(
        child: SafeArea(
          child: Column(
            children: [
              const MooviHeader(title: 'Vérification Chauffeur'),
              Expanded(child: content),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(Map<String, dynamic> data) {
    final items = _itemsOf(data);

    final statuses = {
      for (final d in DriverDoc.values) d: _statusFor(d, items),
    };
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

    // Mise en page « vide » (maquette 18) tant qu'aucune pièce n'est envoyée.
    final emptyLayout = done == 0 && !anyRejected;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            children: [
              Text(
                approved
                    ? 'Votre compte chauffeur est activé. Bonne route !'
                    : 'Veuillez compléter les informations pour activer votre compte chauffeur',
                style: TextStyle(
                  fontSize: 15,
                  height: 1.45,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
              const SizedBox(height: 16),
              _ProgressCard(done: done, total: total, phase: phase),
              const SizedBox(height: 16),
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
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: switch (phase) {
            _Phase.approved => _BottomButton(
                label: 'Accéder au mode chauffeur',
                icon: Icons.arrow_forward_rounded,
                onPressed: _openDriverMode,
              ),
            _Phase.submitted => const _BottomButton(
                label: 'En cours de validation · sous 24h',
                icon: Icons.hourglass_top_rounded,
                onPressed: null,
              ),
            _ => _BottomButton(
                label: 'Soumettre pour validation',
                icon: Icons.send_rounded,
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
  const _ProgressCard({
    required this.done,
    required this.total,
    required this.phase,
  });

  final int done;
  final int total;
  final _Phase phase;

  @override
  Widget build(BuildContext context) {
    final ratio = total == 0 ? 0.0 : done / total;

    final (IconData chipIcon, String chipText, Color chipBg, Color chipFg) =
        switch (phase) {
      _Phase.approved => (
          Icons.verified_rounded,
          'Compte chauffeur validé',
          const Color(0xFFD6F2E1),
          _green
        ),
      _Phase.submitted => (
          Icons.hourglass_top_rounded,
          'En cours de validation · sous 24h',
          const Color(0xFFFFE28A),
          const Color(0xFF5C4A00)
        ),
      _Phase.rejected => (
          Icons.error_rounded,
          'Pièces refusées : renvoyez-les',
          const Color(0xFFFFD9D6),
          _red
        ),
      _Phase.collecting => (
          Icons.check_circle_rounded,
          'Validation sous 24h',
          const Color(0xFFFFE28A),
          const Color(0xFF5C4A00)
        ),
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: MooviGradient.card,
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
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: _ink,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFD4AE),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${(ratio * 100).round()}%',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: MooviGradient.brownCard,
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
                color: const Color(0xFFFFD4AE),
                borderRadius: BorderRadius.circular(6),
              ),
              alignment: Alignment.centerLeft,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: c.maxWidth * ratio,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [MooviGradient.brownCard, MooviGradient.start],
                  ),
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
                  child: Text(
                    chipText,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: chipFg,
                    ),
                  ),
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

  /// true = disposition de la maquette 18 (bouton pleine largeur sous le titre).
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
            fontSize: 16,
            height: 1.25,
            fontWeight: FontWeight.w600,
            color: _ink,
          ),
        ),
        const SizedBox(height: 4),
        _StatusLabel(status: status),
        if (reason != null && status == DocStatus.rejected) ...[
          const SizedBox(height: 4),
          Text(
            reason!,
            style: const TextStyle(fontSize: 12, height: 1.3, color: _red),
          ),
        ],
      ],
    );

    final iconBox = Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        color: sent ? Colors.white : MooviGradient.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Icon(doc.icon, size: 24, color: _ink),
    );

    if (expanded) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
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
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: MooviGradient.end,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(doc.actionIcon, color: Colors.white, size: 22),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: TextButton(
                onPressed: uploading ? null : onPressed,
                style: TextButton.styleFrom(
                  backgroundColor: MooviGradient.card,
                  disabledBackgroundColor: MooviGradient.card,
                  foregroundColor: _ink,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: _ButtonContent(
                  label: status == DocStatus.rejected
                      ? 'Renvoyer le document'
                      : doc.actionLabel,
                  uploading: uploading,
                  color: _ink,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Disposition compacte (maquette 19)
    final verified = status == DocStatus.verified;
    final missing = status == DocStatus.missing;

    final Color bg;
    final Color fg;
    if (verified) {
      bg = Colors.white.withValues(alpha: 0.5);
      fg = _ink.withValues(alpha: 0.35);
    } else if (missing) {
      bg = MooviGradient.end;
      fg = Colors.white;
    } else {
      bg = Colors.white;
      fg = _ink;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: missing ? Colors.white : MooviGradient.card,
        borderRadius: BorderRadius.circular(26),
        border: status == DocStatus.pending
            ? Border.all(color: const Color(0xFFFFD4AE), width: 1.5)
            : null,
      ),
      child: Row(
        children: [
          iconBox,
          const SizedBox(width: 14),
          Expanded(child: title),
          const SizedBox(width: 10),
          SizedBox(
            width: 124,
            height: 48,
            child: TextButton(
              // Une pièce vérifiée ne peut plus être remplacée.
              onPressed: verified || uploading ? null : onPressed,
              style: TextButton.styleFrom(
                backgroundColor: bg,
                disabledBackgroundColor: bg,
                foregroundColor: fg,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: _ButtonContent(
                label: doc.actionLabel,
                uploading: uploading,
                color: fg,
                fontSize: 12.5,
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
              style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w600,
                  color: color)),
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
    final (IconData? icon, Color color, String label) = switch (status) {
      DocStatus.verified => (Icons.check_circle_rounded, _green, 'VÉRIFIÉ'),
      DocStatus.pending => (Icons.schedule_rounded, _amber, 'EN ATTENTE'),
      DocStatus.rejected => (Icons.error_rounded, _red, 'REFUSÉ'),
      DocStatus.missing => (null, _salmon, 'NON TÉLÉCHARGÉ'),
    };

    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
        ],
        Flexible(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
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

// -----------------------------------------------------------------------------
// Bouton du bas
// -----------------------------------------------------------------------------

class _BottomButton extends StatelessWidget {
  const _BottomButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.loading = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    final fg =
        enabled ? MooviGradient.end : Colors.white.withValues(alpha: 0.75);

    return SizedBox(
      width: double.infinity,
      height: 62,
      child: ElevatedButton(
        onPressed: enabled ? onPressed : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.white,
          disabledBackgroundColor: Colors.white.withValues(alpha: 0.35),
          foregroundColor: fg,
          disabledForegroundColor: fg,
          elevation: enabled ? 6 : 0,
          shadowColor: Colors.black26,
          shape: const StadiumBorder(),
        ),
        child: loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    strokeWidth: 2.5, color: MooviGradient.end),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Icon(icon, size: 22),
                ],
              ),
      ),
    );
  }
}
