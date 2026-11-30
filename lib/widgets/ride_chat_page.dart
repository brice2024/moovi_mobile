import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_client.dart';
import '../services/contact_service.dart';
import '../services/messaging_service.dart';
import '../theme/moovi_tokens.dart';

/// Discussion d'une course entre le passager et le chauffeur.
///
/// Utilisée des deux côtés (suivi client et course active chauffeur) :
/// messages en direct (`ride:message`), bulles orange-rouge pour mes
/// messages et pêche pour l'autre personne, signalement d'un message (appui
/// long) ou de l'utilisateur, blocage. Lecture seule quand la course n'est
/// plus en cours (`CHAT_CLOSED`) ou si l'un des deux a bloqué l'autre.
class RideChatPage extends StatefulWidget {
  const RideChatPage({
    super.key,
    required this.rideId,
    required this.otherName,
    this.otherPhotoUrl,
    this.otherUserId,
    this.otherPhone,
  });

  final String rideId;

  /// Nom affiché de l'autre participant.
  final String otherName;
  final String? otherPhotoUrl;

  /// Identifiant utilisateur de l'autre participant (`driverUserId` /
  /// `clientUserId` de la course) : signalement et blocage.
  final String? otherUserId;

  /// Téléphone de l'autre participant (bouton d'appel).
  final String? otherPhone;

  @override
  State<RideChatPage> createState() => _RideChatPageState();
}

class _RideChatPageState extends State<RideChatPage> {
  final _service = MessagingService.instance;
  final _input = TextEditingController();
  final _inputFocus = FocusNode();

  StreamSubscription<List<RideChatMessage>>? _messagesSub;
  StreamSubscription<bool>? _openSub;

  List<RideChatMessage> _server = const [];

  /// Mes messages envoyés pas encore présents dans la liste du serveur.
  final List<RideChatMessage> _local = [];

  bool _loading = true;
  Object? _loadError;

  /// Discussion ouverte d'après le statut de la course (null = inconnu).
  bool? _open;

  /// L'API a refusé un envoi : `CHAT_CLOSED`.
  bool _closedByServer = false;

  /// J'ai bloqué l'autre participant.
  bool _iBlocked = false;

  /// L'API a refusé un envoi : `BLOCKED` (blocage de l'un ou de l'autre).
  bool _blockedByServer = false;

  bool _sending = false;
  bool _busy = false;

  bool get _closed => _closedByServer || _open == false;
  bool get _readOnly => _closed || _iBlocked || _blockedByServer;
  String get _firstName {
    final n = widget.otherName.trim();
    return n.isEmpty ? 'votre contact' : n.split(' ').first;
  }

  @override
  void initState() {
    super.initState();
    _listen();
    _openSub = _service.chatOpenStream(widget.rideId).listen((open) {
      if (mounted && open != _open) setState(() => _open = open);
    }, onError: (_) {});
    final other = widget.otherUserId;
    if (other != null && other.isNotEmpty) {
      _service.isBlocked(other).then((blocked) {
        if (mounted && blocked) setState(() => _iBlocked = true);
      }, onError: (_) {});
    }
    _input.addListener(() => setState(() {}));
  }

  void _listen() {
    _messagesSub?.cancel();
    _messagesSub = _service.messagesStream(widget.rideId).listen((messages) {
      if (!mounted) return;
      setState(() {
        _server = messages;
        _loading = false;
        _loadError = null;
        final ids = {for (final m in messages) m.id};
        _local.removeWhere((m) => ids.contains(m.id));
      });
    }, onError: (Object e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e;
      });
    });
  }

  @override
  void dispose() {
    _messagesSub?.cancel();
    _openSub?.cancel();
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  List<RideChatMessage> get _messages {
    final ids = {for (final m in _server) m.id};
    final all = [
      ..._server,
      for (final m in _local)
        if (!ids.contains(m.id)) m,
    ];
    all.sort((a, b) {
      final da = a.createdAt, db = b.createdAt;
      if (da == null || db == null) return 0;
      return da.compareTo(db);
    });
    return all;
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending || _readOnly) return;
    setState(() => _sending = true);
    try {
      final message = await _service.sendMessage(widget.rideId, text);
      if (!mounted) return;
      _input.clear();
      setState(() {
        if (message.id.isNotEmpty && !_server.any((m) => m.id == message.id)) {
          _local.add(message);
        }
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'CHAT_CLOSED' || e.statusCode == 409) {
        setState(() => _closedByServer = true);
      } else if (e.code == 'BLOCKED' || e.statusCode == 403) {
        setState(() => _blockedByServer = true);
      } else {
        _toast('Message non envoyé : ${errorMessage(e)}');
      }
    } catch (e) {
      if (mounted) _toast('Message non envoyé : ${errorMessage(e)}');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _onBubbleLongPress(RideChatMessage message) async {
    HapticFeedback.selectionClick();
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading:
                    const Icon(Icons.copy_rounded, color: MooviColors2.ink),
                title: const Text('Copier le message', style: MooviText.body),
                onTap: () => Navigator.pop(ctx, 'copy'),
              ),
              if (!message.isMine && message.id.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.flag_outlined,
                      color: MooviColors2.danger),
                  title: Text('Signaler ce message',
                      style:
                          MooviText.body.copyWith(color: MooviColors2.danger)),
                  onTap: () => Navigator.pop(ctx, 'report'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: message.content));
      if (mounted) _toast('Message copié.');
      return;
    }
    final reason = await _askReason('Signaler ce message');
    if (reason == null || !mounted) return;
    await _run(
      () => _service.reportMessage(widget.rideId, message.id, reason: reason),
      success: 'Merci, le message a été signalé à l\'équipe Moovi.',
    );
  }

  Future<void> _reportUser() async {
    final userId = widget.otherUserId;
    if (userId == null) return;
    final reason = await _askReason('Signaler $_firstName');
    if (reason == null || !mounted) return;
    await _run(
      () => _service.reportUser(userId, reason: reason, rideId: widget.rideId),
      success: 'Merci, votre signalement a été transmis à l\'équipe Moovi.',
    );
  }

  Future<void> _toggleBlock() async {
    final userId = widget.otherUserId;
    if (userId == null) return;
    if (_iBlocked) {
      final done = await _run(() => _service.unblockUser(userId),
          success: '$_firstName est débloqué.');
      if (done && mounted) {
        setState(() {
          _iBlocked = false;
          _blockedByServer = false;
        });
      }
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text('Bloquer $_firstName ?', style: MooviText.heading),
        content: const Text(
          'Vous ne pourrez plus échanger de messages avec cette personne. '
          'Vous pourrez la débloquer depuis ce menu.',
          style: MooviText.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler',
                style: TextStyle(color: MooviColors2.textGrey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Bloquer',
                style: TextStyle(
                    color: MooviColors2.danger, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final done = await _run(() => _service.blockUser(userId),
        success: '$_firstName est bloqué.');
    if (done && mounted) setState(() => _iBlocked = true);
  }

  /// Lance une action réseau avec indicateur et message de résultat.
  Future<bool> _run(Future<void> Function() action,
      {required String success}) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) _toast(success);
      return true;
    } catch (e) {
      if (mounted) _toast(errorMessage(e));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Motif du signalement (choix + précision facultative).
  Future<String?> _askReason(String title) => showDialog<String>(
        context: context,
        builder: (_) => _ReportReasonDialog(title: title),
      );

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final phone = widget.otherPhone;
    final canModerate =
        widget.otherUserId != null && widget.otherUserId!.isNotEmpty;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        foregroundColor: MooviColors2.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        leading: IconButton(
          tooltip: 'Retour',
          icon:
              const Icon(Icons.arrow_back_rounded, color: MooviColors2.action),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: MooviColors2.border),
        ),
        title: Row(
          children: [
            _Avatar(name: widget.otherName, photoUrl: widget.otherPhotoUrl),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.otherName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: MooviColors2.ink,
                    ),
                  ),
                  Text(
                    _closed ? 'Discussion fermée' : 'Course en cours',
                    style: MooviText.muted.copyWith(fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (phone != null && phone.isNotEmpty)
            IconButton(
              tooltip: 'Appeler',
              icon: const Icon(Icons.call_outlined, color: MooviColors2.action),
              onPressed: () => ContactService.call(context, phone),
            ),
          if (canModerate)
            PopupMenuButton<String>(
              tooltip: 'Plus d\'options',
              icon:
                  const Icon(Icons.more_vert_rounded, color: MooviColors2.ink),
              color: Colors.white,
              onSelected: (v) => v == 'report' ? _reportUser() : _toggleBlock(),
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'report',
                  child: Text('Signaler', style: MooviText.body),
                ),
                PopupMenuItem(
                  value: 'block',
                  child: Text(
                    _iBlocked
                        ? 'Débloquer cet utilisateur'
                        : 'Bloquer cet utilisateur',
                    style: MooviText.body.copyWith(
                        color:
                            _iBlocked ? MooviColors2.ink : MooviColors2.danger),
                  ),
                ),
              ],
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          if (_busy)
            const LinearProgressIndicator(
              minHeight: 2,
              color: MooviColors2.action,
              backgroundColor: MooviColors2.peach,
            ),
          Expanded(child: _buildMessages()),
          _readOnly ? _buildReadOnlyBanner() : _buildComposer(),
        ],
      ),
    );
  }

  Widget _buildMessages() {
    final messages = _messages;
    if (_loading && messages.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: MooviColors2.action),
      );
    }
    if (_loadError != null && messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Impossible de charger la discussion.\n${errorMessage(_loadError!)}',
                textAlign: TextAlign.center,
                style: MooviText.muted,
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () {
                  setState(() {
                    _loading = true;
                    _loadError = null;
                  });
                  _listen();
                },
                child: const Text('Réessayer',
                    style: TextStyle(color: MooviColors2.action)),
              ),
            ],
          ),
        ),
      );
    }
    if (messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: const BoxDecoration(
                  color: MooviColors2.peach,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.chat_bubble_outline_rounded,
                    color: MooviColors2.action, size: 30),
              ),
              const SizedBox(height: 14),
              Text(
                _readOnly
                    ? 'Aucun message pour cette course.'
                    : 'Envoyez un message à $_firstName.',
                textAlign: TextAlign.center,
                style: MooviText.muted.copyWith(fontSize: 14),
              ),
            ],
          ),
        ),
      );
    }

    // Du plus récent au plus ancien (liste inversée), avec un séparateur
    // au changement de jour.
    final items = <Object>[];
    DateTime? previousDay;
    for (final m in messages) {
      final at = m.createdAt;
      final day = at == null ? null : DateUtils.dateOnly(at);
      if (day != null && day != previousDay) {
        items.add(day);
        previousDay = day;
      }
      items.add(m);
    }
    final reversed = items.reversed.toList();

    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      itemCount: reversed.length,
      itemBuilder: (_, i) {
        final item = reversed[i];
        if (item is DateTime) return _DaySeparator(day: item);
        final m = item as RideChatMessage;
        return _Bubble(
          message: m,
          onLongPress: () => _onBubbleLongPress(m),
        );
      },
    );
  }

  Widget _buildComposer() {
    final bottom = MediaQuery.of(context).padding.bottom;
    final canSend = _input.text.trim().isNotEmpty && !_sending;
    return Container(
      padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: MooviColors2.border)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _input,
              focusNode: _inputFocus,
              minLines: 1,
              maxLines: 4,
              maxLength: kRideChatMaxLength,
              textCapitalization: TextCapitalization.sentences,
              cursorColor: MooviColors2.action,
              style: MooviText.body,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                hintText: 'Votre message…',
                hintStyle: MooviText.muted.copyWith(fontSize: 14),
                counterText: '',
                filled: true,
                fillColor: MooviColors2.chipGrey,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide:
                      const BorderSide(color: MooviColors2.action, width: 1.2),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Tooltip(
            message: 'Envoyer',
            child: Material(
              color: canSend
                  ? MooviColors2.action
                  : MooviColors2.action.withValues(alpha: 0.35),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: canSend ? _send : null,
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: _sending
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.send_rounded,
                          color: Colors.white, size: 21),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReadOnlyBanner() {
    final bottom = MediaQuery.of(context).padding.bottom;
    final String text;
    final IconData icon;
    if (_iBlocked) {
      icon = Icons.block_rounded;
      text = 'Vous avez bloqué $_firstName : vous ne pouvez plus échanger '
          'de messages.';
    } else if (_blockedByServer) {
      icon = Icons.block_rounded;
      text = 'Vous ne pouvez plus échanger de messages avec $_firstName.';
    } else {
      icon = Icons.lock_outline_rounded;
      text = 'Discussion fermée : la course n\'est plus en cours. '
          'Les messages restent consultables.';
    }
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(18, 14, 12, 14 + bottom),
      decoration: const BoxDecoration(
        color: MooviColors2.peach,
        border: Border(top: BorderSide(color: MooviColors2.peachStrong)),
      ),
      child: Row(
        children: [
          Icon(icon, color: MooviColors2.brown, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, color: MooviColors2.brown),
            ),
          ),
          if (_iBlocked)
            TextButton(
              onPressed: _busy ? null : _toggleBlock,
              child: const Text('Débloquer',
                  style: TextStyle(
                      color: MooviColors2.action, fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }
}

String _two(int v) => v.toString().padLeft(2, '0');

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.onLongPress});

  final RideChatMessage message;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final mine = message.isMine;
    final at = message.createdAt;
    final time = at == null ? '' : '${_two(at.hour)}:${_two(at.minute)}';
    final maxWidth = MediaQuery.of(context).size.width * 0.76;
    const r = Radius.circular(18);
    const tail = Radius.circular(5);

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Material(
            color: mine ? MooviColors2.action : MooviColors2.peach,
            borderRadius: BorderRadius.only(
              topLeft: r,
              topRight: r,
              bottomLeft: mine ? r : tail,
              bottomRight: mine ? tail : r,
            ),
            child: InkWell(
              onLongPress: onLongPress,
              borderRadius: BorderRadius.circular(18),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 9, 14, 7),
                child: Column(
                  crossAxisAlignment:
                      mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                  children: [
                    Text(
                      message.content,
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.3,
                        color: mine ? Colors.white : MooviColors2.ink,
                      ),
                    ),
                    if (time.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        time,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: mine
                              ? Colors.white.withValues(alpha: 0.8)
                              : MooviColors2.textGrey,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DaySeparator extends StatelessWidget {
  const _DaySeparator({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final diff = today.difference(day).inDays;
    final label = diff == 0
        ? 'Aujourd\'hui'
        : diff == 1
            ? 'Hier'
            : '${_two(day.day)}/${_two(day.month)}/${day.year}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: MooviColors2.chipGrey,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(label, style: MooviText.muted.copyWith(fontSize: 11.5)),
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, this.photoUrl});

  final String name;
  final String? photoUrl;

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    final fallback = Container(
      color: MooviColors2.peach,
      alignment: Alignment.center,
      child: Text(
        initial,
        style: const TextStyle(
          color: MooviColors2.action,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    final url = photoUrl;
    return ClipOval(
      child: SizedBox(
        width: 38,
        height: 38,
        child: url == null || url.isEmpty
            ? fallback
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => fallback,
              ),
      ),
    );
  }
}

/// Dialogue « Signaler » : motif à choisir et précision facultative. Il
/// possède (et libère) le contrôleur du champ de précision.
class _ReportReasonDialog extends StatefulWidget {
  const _ReportReasonDialog({required this.title});

  final String title;

  @override
  State<_ReportReasonDialog> createState() => _ReportReasonDialogState();
}

class _ReportReasonDialogState extends State<_ReportReasonDialog> {
  static const _reasons = [
    'Propos insultants ou menaçants',
    'Harcèlement',
    'Contenu inapproprié',
    'Arnaque ou spam',
    'Autre',
  ];

  final _details = TextEditingController();
  String? _selected;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    return AlertDialog(
      backgroundColor: Colors.white,
      title: Text(widget.title, style: MooviText.heading),
      contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final r in _reasons)
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: Icon(
                  selected == r
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: selected == r
                      ? MooviColors2.action
                      : MooviColors2.textGrey,
                ),
                title: Text(r, style: MooviText.body),
                onTap: () => setState(() => _selected = r),
              ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: TextField(
                controller: _details,
                maxLength: 300,
                minLines: 1,
                maxLines: 3,
                cursorColor: MooviColors2.action,
                style: MooviText.body,
                decoration: InputDecoration(
                  hintText: 'Précisez (facultatif)',
                  hintStyle: MooviText.muted,
                  filled: true,
                  fillColor: MooviColors2.chipGrey,
                  counterStyle: MooviText.muted.copyWith(fontSize: 11),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
                    borderSide:
                        const BorderSide(color: MooviColors2.action, width: 1.5),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler',
              style: TextStyle(color: MooviColors2.textGrey)),
        ),
        TextButton(
          onPressed: selected == null
              ? null
              : () {
                  final more = _details.text.trim();
                  Navigator.pop(
                      context, more.isEmpty ? selected : '$selected : $more');
                },
          child: const Text('Signaler',
              style: TextStyle(
                  color: MooviColors2.action, fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}
