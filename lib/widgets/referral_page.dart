// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_client.dart';
import '../services/contact_service.dart';
import '../theme/moovi_countries.dart';

/// Parrainage : code à partager, gains, filleuls et saisie du code d'un parrain.
///
/// Règle (API) : quand un filleul règle sa première course, le parrain et le
/// filleul reçoivent chacun un crédit, déduit de leurs prochaines courses.
class ReferralPage extends StatefulWidget {
  const ReferralPage({super.key});

  @override
  State<ReferralPage> createState() => _ReferralPageState();
}

class _ReferralPageState extends State<ReferralPage> {
  static const _orange = Color(0xFFFF7A00);

  Map<String, dynamic>? _data;
  String? _error;
  bool _applying = false;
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
      final data = await ApiClient.instance.request('GET', '/api/users/me/referral');
      if (mounted) {
        setState(() {
          _data = data;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(e));
    }
  }

  /// Montant dans la monnaie renvoyée par l'API (sinon celle de
  /// l'utilisateur), avec séparateur de milliers : « 1 000 FCFA ».
  String _money(dynamic amount) =>
      formatMoney(asNum(amount), currency: _data?['currency']?.toString());

  String get _code => _data?['referralCode']?.toString() ?? '';

  String get _shareText =>
      'Je t\'offre un bonus sur Moovi ! Inscris-toi avec mon code $_code : '
      'nous recevons chacun ${_money(_data?['rewardAmount'])} de réduction après ta première course.';

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _code));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Code copié')));
  }

  Future<void> _shareWhatsApp() => ContactService.open(
      context, 'https://wa.me/?text=${Uri.encodeComponent(_shareText)}');

  Future<void> _apply() async {
    final code = _codeInput.text.trim();
    if (code.isEmpty || _applying) return;
    setState(() => _applying = true);
    try {
      await ApiClient.instance
          .request('POST', '/api/users/me/referral/apply', body: {'code': code});
      _codeInput.clear();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Code enregistré : votre bonus arrive après votre première course réglée.')));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Widget _card({required Widget child, EdgeInsets? padding}) => Container(
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        padding: padding ?? const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
        child: child,
      );

  Widget _stat(String label, String value) => Expanded(
        child: Column(children: [
          Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(label, textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.grey)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      backgroundColor: const Color(0xFFF6F6F8),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 0.5,
        title: const Text('Parrainage', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
      body: data == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator(color: _orange)
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error!, textAlign: TextAlign.center),
                      TextButton(onPressed: _load, child: const Text('Réessayer')),
                    ]))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
                // Explication + code
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFFFF7A00), Color(0xFFFF9A3C)]),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Icon(Icons.card_giftcard, color: Colors.white, size: 32),
                    const SizedBox(height: 8),
                    Text('Gagnez ${_money(data['rewardAmount'])} par ami parrainé',
                        style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(
                      'Votre ami s\'inscrit avec votre code. Dès qu\'il a réglé sa première course, '
                      'vous recevez chacun ${_money(data['rewardAmount'])}, déduits automatiquement de vos prochaines courses.',
                      style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.35),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                      child: Row(children: [
                        Expanded(
                          child: SelectableText(_code,
                              style: const TextStyle(fontSize: 22, letterSpacing: 2,
                                  fontWeight: FontWeight.w900, color: _orange)),
                        ),
                        IconButton(onPressed: _copy, icon: const Icon(Icons.copy), tooltip: 'Copier'),
                      ]),
                    ),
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
                  ]),
                ),

                // Gains
                _card(
                  child: Row(children: [
                    _stat('Crédit disponible', _money(data['availableCredit'])),
                    _stat('Amis récompensés', '${data['rewardedCount'] ?? 0}'),
                    _stat('En attente de leur 1re course', '${data['pendingCount'] ?? 0}'),
                  ]),
                ),

                // Saisir le code d'un parrain (nouveaux comptes)
                if (data['canApplyCode'] == true)
                  _card(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Vous avez été invité par un ami ?',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      const Text('Saisissez son code avant votre première course.',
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
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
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
                  ),
                if (data['referredBy'] is Map)
                  _card(
                    child: Row(children: [
                      const Icon(Icons.handshake_outlined, color: _orange),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          (data['referredBy'] as Map)['status'] == 'rewarded'
                              ? 'Parrainé par ${(data['referredBy'] as Map)['firstName'] ?? 'un ami'} : bonus reçu.'
                              : 'Parrainé par ${(data['referredBy'] as Map)['firstName'] ?? 'un ami'} : '
                                  'votre bonus arrive après votre première course réglée.',
                        ),
                      ),
                    ]),
                  ),

                // Filleuls
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                  child: Text('Mes filleuls',
                      style: TextStyle(fontWeight: FontWeight.w700, color: Colors.grey.shade700)),
                ),
                _card(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(children: [
                    for (final r in (data['referrals'] as List? ?? const []))
                      if (r is Map)
                        ListTile(
                          leading: CircleAvatar(
                            backgroundColor: const Color(0xFFFFF1E5),
                            child: Text((r['firstName']?.toString() ?? '?').characters.first.toUpperCase(),
                                style: const TextStyle(color: _orange, fontWeight: FontWeight.w700)),
                          ),
                          title: Text(r['firstName']?.toString() ?? 'Filleul'),
                          subtitle: Text(r['status'] == 'rewarded'
                              ? 'Bonus reçu'
                              : 'En attente de sa première course'),
                          trailing: r['status'] == 'rewarded'
                              ? Text('+${_money(r['rewardAmount'])}',
                                  style: const TextStyle(color: Colors.green, fontWeight: FontWeight.w700))
                              : const Icon(Icons.hourglass_empty, color: Colors.grey),
                        ),
                    if ((data['referrals'] as List? ?? const []).isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: Text('Pas encore de filleul : partagez votre code !',
                            style: TextStyle(color: Colors.grey)),
                      ),
                  ]),
                ),
              ]),
            ),
    );
  }
}
