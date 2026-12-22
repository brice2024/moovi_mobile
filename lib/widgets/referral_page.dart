import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_client.dart';
import '../services/contact_service.dart';
import '../services/install_referrer.dart';
import '../theme/moovi_countries.dart';

/// Types de notification du parrainage : un appui ouvre [ReferralPage].
const referralNotificationTypes = {
  'referral_joined',
  'referral_first_ride',
  'referral_goal_reached',
  'free_ride_available',
  'free_ride_cancelled',
};

/// « Parraine tes amis » : programme « Invite 5 amis » (`GET /api/users/me/referral`).
///
/// Quand `goal` filleuls (5 par défaut) ont chacun fait leur première course
/// payée, le parrain gagne une course gratuite, prise en charge par Moovi et
/// validée par l'administration. Elle s'applique d'office à sa course
/// suivante dès qu'elle est utilisable.
class ReferralPage extends StatefulWidget {
  const ReferralPage({super.key});

  @override
  State<ReferralPage> createState() => _ReferralPageState();
}

class _ReferralPageState extends State<ReferralPage> {
  static const _orange = Color(0xFFFF7A00);
  static const _green = Color(0xFF1E9E5A);

  Map<String, dynamic>? _data;
  String? _error;
  bool _applying = false;
  bool _prefilled = false;
  final _codeInput = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _codeInput.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data =
          await ApiClient.instance.request('GET', '/api/users/me/referral');
      if (mounted) {
        setState(() {
          _data = data;
          _error = null;
        });
      }
      if (data['canApplyCode'] == true) await _prefillInviteCode();
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(e));
    }
  }

  /// Inscrit sans code après une installation depuis un lien d'invitation :
  /// le code du parrain est proposé (pas le sien), une seule fois (un code
  /// effacé ne revient pas à l'actualisation).
  Future<void> _prefillInviteCode() async {
    if (_prefilled) return;
    _prefilled = true;
    final code = await InstallReferrer.instance.inviteCode();
    if (code == null || code == _code || !mounted) return;
    if (_codeInput.text.trim().isEmpty) setState(() => _codeInput.text = code);
  }

  Map<String, dynamic> _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : const {};

  String get _code => _data?['referralCode']?.toString() ?? '';
  String get _link => _data?['inviteLink']?.toString() ?? '';
  Map<String, dynamic> get _program => _map(_data?['program']);
  Map<String, dynamic> get _stats => _map(_data?['stats']);
  Map<String, dynamic> get _progress => _map(_data?['progress']);
  int get _goal {
    final goal = asNum(_program['goal'] ?? _progress['goal'])?.toInt() ?? 5;
    return goal < 1 ? 5 : goal;
  }

  int get _done => asNum(_progress['done'])?.toInt() ?? 0;

  /// Message partagé (rédigé par l'API, avec le lien) ; à défaut, le code seul.
  String get _shareText {
    final message = _data?['shareMessage']?.toString() ?? '';
    if (message.isNotEmpty) return message;
    return 'Rejoins-moi sur Moovi ! Inscris-toi avec mon code $_code'
        '${_link.isEmpty ? '' : ' : $_link'}';
  }

  /// « 12/01/2027 à 08:30 », à l'heure du téléphone.
  String _date(dynamic iso) {
    final parsed = DateTime.tryParse(iso?.toString() ?? '');
    if (parsed == null) return '';
    final d = parsed.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} à ${two(d.hour)}:${two(d.minute)}';
  }

  void _snack(String text, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: error ? Colors.red : null,
    ));
  }

  Future<void> _copy(String text, String done) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) _snack(done);
  }

  Future<void> _shareWhatsApp() => ContactService.open(
      context, 'https://wa.me/?text=${Uri.encodeComponent(_shareText)}');

  /// SMS : iOS attend « sms:&body= », Android « sms:?body= ».
  Future<void> _shareSms() {
    final separator = defaultTargetPlatform == TargetPlatform.iOS ? '&' : '?';
    return ContactService.open(
        context, 'sms:${separator}body=${Uri.encodeComponent(_shareText)}');
  }

  Future<void> _apply() async {
    final code = _codeInput.text.trim();
    if (code.isEmpty || _applying) return;
    setState(() => _applying = true);
    try {
      await ApiClient.instance.request('POST', '/api/users/me/referral/apply',
          body: {'code': code});
      _codeInput.clear();
      if (!mounted) return;
      _snack('Code enregistré : faites votre première course pour aider '
          'votre parrain à gagner sa course gratuite.');
      await _load();
    } catch (e) {
      if (mounted) _snack(errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  Widget _card({required Widget child, EdgeInsets? padding, Color? color}) =>
      // Material (et non un simple fond) : les tuiles cliquables de la carte
      // (« Comment ça marche ? ») y dessinent leur effet d'appui.
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Material(
          color: color ?? Colors.white,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: padding ?? const EdgeInsets.all(16),
            child: child,
          ),
        ),
      );

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        child: Text(title,
            style: TextStyle(
                fontWeight: FontWeight.w700, color: Colors.grey.shade700)),
      );

  Widget _stat(String label, int value) => Expanded(
        child: Column(children: [
          Text('$value',
              style:
                  const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.grey)),
        ]),
      );

  Widget _notice(IconData icon, String text, {Color color = Colors.grey}) =>
      _card(
        color: color.withValues(alpha: 0.08),
        child: Row(children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        ]),
      );

  Widget _hero() {
    final paused = _program['enabled'] == false;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
            colors: [Color(0xFFFF7A00), Color(0xFFFF9A3C)]),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.card_giftcard, color: Colors.white, size: 32),
        const SizedBox(height: 8),
        Text('Invite $_goal amis et gagne 1 course gratuite !',
            style: const TextStyle(
                color: Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text(
          'Partagez votre lien. Quand $_goal amis se sont inscrits avec votre '
          'code et ont fait leur première course payée, Moovi vous offre une '
          'course : vous ne payez rien, le chauffeur est payé par Moovi.',
          style:
              const TextStyle(color: Colors.white, fontSize: 13, height: 1.35),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Expanded(
              child: SelectableText(_code,
                  style: const TextStyle(
                      fontSize: 22,
                      letterSpacing: 2,
                      fontWeight: FontWeight.w900,
                      color: _orange)),
            ),
            IconButton(
              onPressed: () => _copy(_code, 'Code copié'),
              icon: const Icon(Icons.copy),
              tooltip: 'Copier le code',
            ),
          ]),
        ),
        if (!paused) ...[
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF25D366),
                  padding: const EdgeInsets.symmetric(vertical: 12)),
              onPressed: _shareWhatsApp,
              icon: const Icon(Icons.chat),
              label: const Text('Partager sur WhatsApp'),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white)),
                onPressed: _shareSms,
                icon: const Icon(Icons.sms_outlined, size: 18),
                label: const Text('SMS'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white)),
                onPressed: () => _copy(_link.isEmpty ? _shareText : _link,
                    'Lien d\'invitation copié'),
                icon: const Icon(Icons.link, size: 18),
                label: const Text('Copier le lien'),
              ),
            ),
          ]),
        ],
      ]),
    );
  }

  Widget _progressCard() {
    final inReview = asNum(_stats['inReview'])?.toInt() ?? 0;
    final ratio = _goal <= 0 ? 0.0 : (_done / _goal).clamp(0.0, 1.0);
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('$_done / $_goal amis ont fait leur première course',
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          if (_done >= _goal) const Icon(Icons.emoji_events, color: _orange),
        ]),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 10,
            color: _done >= _goal ? _green : _orange,
            backgroundColor: const Color(0xFFFFF1E5),
          ),
        ),
        const SizedBox(height: 14),
        Row(children: [
          _stat('Invitations', asNum(_stats['invitations'])?.toInt() ?? 0),
          _stat('Inscriptions', asNum(_stats['signups'])?.toInt() ?? 0),
          _stat('Premières courses', asNum(_stats['firstRides'])?.toInt() ?? 0),
        ]),
        if (inReview > 0) ...[
          const SizedBox(height: 10),
          Text(
            inReview == 1
                ? '1 première course est en cours de vérification par Moovi.'
                : '$inReview premières courses sont en cours de vérification par Moovi.',
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ]),
    );
  }

  /// Course gratuite gagnée, selon son statut (null : pas encore gagnée).
  Widget? _freeRideCard() {
    final ride = _data?['freeRide'];
    if (ride is! Map) return null;
    final max = asNum(ride['maxAmount']);
    final cap = max != null && max > 0
        ? ' (jusqu\'à ${formatMoney(max, currency: ride['currency']?.toString())})'
        : '';
    final until = _date(ride['expiresAt']);
    final from = _date(ride['validFrom']);
    final usedAt = _date(ride['usedAt']);
    final (IconData icon, Color color, String title, String text) =
        switch (ride['status']?.toString()) {
      'pending' => (
          Icons.hourglass_top,
          _orange,
          'Objectif atteint !',
          'Votre course gratuite est en cours de validation par Moovi. '
              'Vous serez prévenu dès qu\'elle sera disponible.',
        ),
      'scheduled' => (
          Icons.event_available,
          _orange,
          'Course gratuite validée',
          from.isEmpty
              ? 'Elle sera bientôt utilisable$cap.'
              : 'Utilisable à partir du $from$cap.',
        ),
      'available' => (
          Icons.celebration,
          _green,
          'Course gratuite disponible',
          'Elle s\'applique automatiquement à votre prochaine course$cap'
              '${until.isEmpty ? '' : ', avant le $until'}.',
        ),
      'reserved' => (
          Icons.local_taxi,
          _green,
          'Course gratuite en cours',
          'Elle est appliquée à votre course en cours.',
        ),
      'used' => (
          Icons.check_circle,
          _green,
          'Course gratuite utilisée',
          '${usedAt.isEmpty ? 'Utilisée' : 'Utilisée le $usedAt'}. '
              'Merci d\'avoir fait connaître Moovi !',
        ),
      'expired' => (
          Icons.event_busy,
          Colors.grey,
          'Course gratuite expirée',
          until.isEmpty
              ? 'Elle n\'est plus valable.'
              : 'Elle n\'était plus valable après le $until.',
        ),
      _ => (
          Icons.info_outline,
          Colors.grey,
          'Course gratuite non validée',
          'Contactez le support Moovi pour en savoir plus.',
        ),
    };
    return _card(
      color: color.withValues(alpha: 0.08),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: color, size: 30),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style:
                    const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            const SizedBox(height: 4),
            Text(text, style: const TextStyle(fontSize: 13, height: 1.35)),
          ]),
        ),
      ]),
    );
  }

  Widget _applyCodeCard() => _card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Vous avez été invité par un ami ?',
              style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text('Saisissez son code avant votre première commande.',
              style: TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _codeInput,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  hintText: 'Code de parrainage',
                  isDense: true,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                onSubmitted: (_) => _apply(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _orange),
              onPressed: _applying ? null : _apply,
              child: Text(_applying ? '…' : 'Valider'),
            ),
          ]),
        ]),
      );

  Widget? _referredByCard() {
    final by = _data?['referredBy'];
    if (by is! Map) return null;
    final name = by['firstName']?.toString() ?? 'un ami';
    final text = switch (by['status']?.toString()) {
      'validated' ||
      'rewarded' =>
        'Parrainé par $name : votre première course a compté pour sa course gratuite. Merci !',
      'in_review' =>
        'Parrainé par $name : votre première course est en cours de vérification.',
      'rejected' => 'Parrainé par $name.',
      _ =>
        'Parrainé par $name : faites votre première course pour l\'aider à gagner sa course gratuite.',
    };
    return _card(
      child: Row(children: [
        const Icon(Icons.handshake_outlined, color: _orange),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
      ]),
    );
  }

  Widget _referralTile(Map r) {
    final name = r['firstName']?.toString() ?? '';
    final (String subtitle, Widget trailing) =
        switch (r['status']?.toString()) {
      'validated' || 'rewarded' => (
          'Première course faite',
          const Icon(Icons.check_circle, color: _green),
        ),
      'in_review' => (
          'Première course en cours de vérification',
          const Icon(Icons.schedule, color: _orange),
        ),
      'rejected' => (
          'Non retenu',
          const Icon(Icons.block, color: Colors.grey),
        ),
      _ => (
          'Inscrit · première course à faire',
          const Icon(Icons.hourglass_empty, color: Colors.grey),
        ),
    };
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: const Color(0xFFFFF1E5),
        child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(),
            style:
                const TextStyle(color: _orange, fontWeight: FontWeight.w700)),
      ),
      title: Text(name.isEmpty ? 'Filleul' : name),
      subtitle: Text(subtitle),
      trailing: trailing,
    );
  }

  Widget _rules() => _card(
        padding: EdgeInsets.zero,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            title: const Text('Comment ça marche ?',
                style: TextStyle(fontWeight: FontWeight.w700)),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in [
                '1. Partagez votre lien ou votre code.',
                '2. Votre ami installe Moovi et s\'inscrit avec votre code, '
                    'avant sa première commande.',
                '3. Il fait sa première course payée, en espèces ou en Mobile Money.',
                '4. Au bout de $_goal amis, Moovi valide votre course gratuite '
                    'et vous prévient.',
                'Une seule course gratuite par personne. Les comptes ou courses '
                    'fictifs ne comptent pas et peuvent entraîner l\'exclusion du programme.',
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(line,
                      style: const TextStyle(fontSize: 13, height: 1.35)),
                ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final referrals = [
      for (final r in (data?['referrals'] as List? ?? const []))
        if (r is Map) r,
    ];
    final freeRide = data == null ? null : _freeRideCard();
    final referredBy = data == null ? null : _referredByCard();
    return Scaffold(
      backgroundColor: const Color(0xFFF6F6F8),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 0.5,
        title: const Text('Parraine tes amis',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
      body: data == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator(color: _orange)
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error!, textAlign: TextAlign.center),
                      TextButton(
                          onPressed: _load, child: const Text('Réessayer')),
                    ]))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 32),
                children: [
                  if (_program['excluded'] == true)
                    _notice(Icons.block,
                        'Votre compte ne participe plus au programme de parrainage.',
                        color: Colors.red)
                  else if (_program['enabled'] == false)
                    _notice(
                        Icons.pause_circle_outline,
                        'Le parrainage est suspendu pour le moment. Une course '
                        'gratuite déjà gagnée reste valable.'),
                  // Exclu : son code n'est plus accepté, rien à partager.
                  if (_program['excluded'] != true) _hero(),
                  if (freeRide != null) freeRide,
                  _progressCard(),
                  if (data['canApplyCode'] == true) _applyCodeCard(),
                  if (referredBy != null) referredBy,
                  _section('Mes filleuls'),
                  _card(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(children: [
                      for (final r in referrals) _referralTile(r),
                      if (referrals.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(20),
                          child: Text(
                              'Pas encore de filleul : partagez votre lien !',
                              style: TextStyle(color: Colors.grey)),
                        ),
                    ]),
                  ),
                  _rules(),
                ],
              ),
            ),
    );
  }
}
