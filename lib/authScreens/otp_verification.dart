import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moovi/services/api_client.dart';
import 'package:moovi/services/auth.dart';
import 'package:moovi/theme/moovi_tokens.dart';
import 'package:moovi/widgets/moovi_scaffold.dart';

import 'sign_or_login.dart' show authErrorMessage;

/// « Vérification du numéro » (maquettes 25-26), étape obligatoire de toute
/// connexion ou inscription (voir `Signorlogin`) : 6 cases, validation
/// automatique au 6e chiffre, lien « Renvoyer le code » bloqué pendant le
/// délai imposé par l'API. Code reçu sur WhatsApp (choix de l'écran de
/// connexion) : « Recevoir plutôt le code par SMS » en second choix.
///
/// Après une vérification réussie, la session est ouverte : l'AuthWrapper
/// (première page) affiche « Numéro de téléphone vérifié » (maquette 27),
/// demande le nom si besoin, puis l'accueil. Cet écran se contente donc de
/// revenir à la première page.
///
/// Code de parrainage refusé (`INVALID_REFERRAL_CODE`) : l'utilisateur le
/// corrige sur cet écran ou continue sans code de parrainage ; la
/// vérification repart avec le même code, encore valable (pas de nouveau
/// code ni d'attente du délai de renvoi).
class Otpverification extends StatefulWidget {
  /// Numéro national (sans indicatif).
  final String phoneNumber;

  /// Indicatif, ex. « +212 ».
  final String countryCode;

  /// Mode « Créer un compte » : nom saisi à l'écran précédent.
  final String? firstName;
  final String? lastName;

  /// Code de parrainage saisi à l'inscription (facultatif).
  final String? referralCode;

  /// Code de parrainage corrigé sur cet écran (null : sans code), pour que
  /// le formulaire le reflète si l'utilisateur y revient.
  final ValueChanged<String?>? onReferralCodeChanged;

  const Otpverification({
    super.key,
    required this.phoneNumber,
    required this.countryCode,
    this.firstName,
    this.lastName,
    this.referralCode,
    this.onReferralCodeChanged,
  });

  @override
  State<Otpverification> createState() => _OtpverificationState();
}

class _OtpverificationState extends State<Otpverification> {
  static const int _codeLength = 6;

  late final List<TextEditingController> _controllers;
  late final List<FocusNode> _focusNodes;

  Timer? _timer;
  int _secondsLeft = 0;
  bool _resending = false;
  bool _verifying = false;

  /// Message affiché sous les cases (code refusé par l'API…).
  String? _error;

  /// Code de parrainage envoyé à la vérification (corrigé après un refus) ;
  /// null après « Continuer sans code de parrainage ».
  late String? _referralCode = widget.referralCode;
  bool get _hasError => _error != null;

  bool get _canResend => _secondsLeft == 0;
  String get _code => _controllers.map((c) => c.text).join();
  bool get _isComplete => _code.length == _codeLength;

  @override
  void initState() {
    super.initState();
    _controllers = List.generate(_codeLength, (_) => TextEditingController());
    _focusNodes = List.generate(
      _codeLength,
      (i) => FocusNode(onKeyEvent: (node, event) => _onKey(i, event)),
    );
    // Redessine les cases quand le focus change (bordure renforcée).
    for (final f in _focusNodes) {
      f.addListener(() {
        if (mounted) setState(() {});
      });
    }
    _startTimer(AuthService.instance.resendCooldownSeconds);
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------- Timer

  void _startTimer(int seconds) {
    _timer?.cancel();
    setState(() => _secondsLeft = seconds < 1 ? 1 : seconds);

    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsLeft <= 1) {
        timer.cancel();
        setState(() => _secondsLeft = 0);
      } else {
        setState(() => _secondsLeft--);
      }
    });
  }

  String get _formattedTime {
    final m = (_secondsLeft ~/ 60).toString().padLeft(2, '0');
    final s = (_secondsLeft % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// « sur WhatsApp » ou « par SMS », selon le canal du dernier code.
  static String get _via => AuthService.instance.otpChannel == 'whatsapp'
      ? 'sur WhatsApp'
      : 'par SMS';

  /// Demande un nouveau code, par le canal du code en cours (WhatsApp, ou SMS
  /// après « Recevoir plutôt le code par SMS »). [force] : sans attendre la fin du compte à
  /// rebours (le délai reste imposé par l'API, `OTP_COOLDOWN`). [expired] :
  /// l'ancien code n'était plus valable. [toSms] : « Recevoir plutôt le code
  /// par SMS » (nouveau code par SMS, sans attendre le délai de renvoi).
  Future<void> _resendCode(
      {bool force = false, bool expired = false, bool toSms = false}) async {
    if (!force && !toSms && (!_canResend || _resending || _verifying)) return;
    if (_resending) return;
    setState(() => _resending = true);
    try {
      await AuthService.instance.sendOTP(
        widget.countryCode + widget.phoneNumber,
        channel: toSms ? 'sms' : AuthService.instance.otpChannel,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _resending = false);
      // Délai imposé par l'API (OTP_COOLDOWN) : le compte à rebours reprend.
      final retryAfter = e is ApiException
          ? asNum(e.details?['retryAfterSeconds'])?.toInt()
          : null;
      if (retryAfter != null) _startTimer(retryAfter);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(authErrorMessage(e))),
      );
      return;
    }
    if (!mounted) return;
    _clearCode();
    setState(() {
      _resending = false;
      _error = null;
    });
    _startTimer(AuthService.instance.resendCooldownSeconds);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(expired
              ? "Votre code n'est plus valable : un nouveau code vous a été "
                  'envoyé $_via.'
              : 'Un nouveau code vous a été envoyé $_via.')),
    );
  }

  // ---------------------------------------------------------------- Saisie

  /// Vide les cases et replace le curseur sur la première (après la
  /// reconstruction : les cases sont désactivées pendant la vérification).
  void _clearCode() {
    for (final c in _controllers) {
      c.clear();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNodes.first.requestFocus();
    });
  }

  /// Retour arrière sur une case vide : on recule et on efface la précédente.
  KeyEventResult _onKey(int index, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.backspace &&
        _controllers[index].text.isEmpty &&
        index > 0) {
      _controllers[index - 1].clear();
      _focusNodes[index - 1].requestFocus();
      setState(() {});
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onChanged(int index, String value) {
    if (_hasError) setState(() => _error = null);

    if (value.length >= _codeLength) {
      // Collage / remplissage automatique du code complet.
      for (int i = 0; i < _codeLength; i++) {
        _controllers[i].text = value[i];
      }
    } else {
      // Saisie dans une case déjà remplie : on garde le dernier chiffre tapé.
      if (value.length > 1) {
        final last = value[value.length - 1];
        _controllers[index].text = last;
        _controllers[index].selection =
            const TextSelection.collapsed(offset: 1);
        value = last;
      }
      if (value.isNotEmpty) {
        if (index < _codeLength - 1) _focusNodes[index + 1].requestFocus();
      } else if (index > 0) {
        _focusNodes[index - 1].requestFocus();
      }
    }

    setState(() {});
    // Validation automatique au 6e chiffre (pas de bouton « Vérifier »).
    if (_isComplete) _onVerify();
  }

  // --------------------------------------------------------------- Envoi

  /// Vérifie le code (`POST /api/auth/otp/verify`) ; en cas de refus,
  /// affiche le message de l'API (code incorrect, expiré, trop d'essais…).
  Future<void> _onVerify() async {
    if (_verifying || !_isComplete) return;
    FocusScope.of(context).unfocus();
    final code = _code;
    setState(() {
      _verifying = true;
      _error = null;
    });
    final error = await _verify(code);
    if (!mounted) return;
    if (error == null) {
      _done();
      return;
    }
    if (error is ApiException &&
        error.code == 'INVALID_REFERRAL_CODE' &&
        _referralCode != null) {
      await _onInvalidReferral(error, code);
      return;
    }
    _showError(error);
  }

  /// Vérifie [code] (`POST /api/auth/otp/verify`) ; renvoie l'erreur, ou
  /// null si la session est ouverte.
  Future<Object?> _verify(String code) async {
    try {
      await AuthService.instance.verifyOTPOrThrow(
        code,
        // Conditions cochées à l'écran précédent (obligatoire pour y venir).
        acceptTerms: true,
        firstName: widget.firstName,
        lastName: widget.lastName,
        referralCode: _referralCode,
      );
      return null;
    } catch (e) {
      return e;
    }
  }

  /// Connecté : l'AuthWrapper (première page) affiche « Numéro vérifié »
  /// puis l'accueil.
  void _done() => Navigator.of(context).popUntil((route) => route.isFirst);

  void _showError(Object error) {
    setState(() {
      _verifying = false;
      _error = authErrorMessage(error);
    });
    _clearCode();
  }

  /// Code de parrainage refusé (422 `INVALID_REFERRAL_CODE`) : le compte
  /// n'est pas créé et l'API annule la vérification, le code reçu reste donc
  /// valable. L'utilisateur corrige le code de parrainage ici même ou
  /// continue sans ; la vérification repart avec le même code (ni
  /// nouveau code, ni attente du délai de renvoi), tant que le code corrigé
  /// est refusé.
  Future<void> _onInvalidReferral(ApiException e, String code) async {
    var refusal = e;
    while (true) {
      final corrected = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ReferralFixDialog(
          message: refusal.message,
          initialCode: _referralCode ?? '',
        ),
      );
      if (!mounted) return;
      // Chaîne vide : « Continuer sans code de parrainage ».
      _referralCode = corrected == null || corrected.isEmpty ? null : corrected;
      widget.onReferralCodeChanged?.call(_referralCode);
      final error = await _verify(code);
      if (!mounted) return;
      if (error == null) {
        _done();
        return;
      }
      if (error is ApiException &&
          error.code == 'INVALID_REFERRAL_CODE' &&
          _referralCode != null) {
        refusal = error;
        continue;
      }
      if (error is ApiException &&
          const {'OTP_EXPIRED', 'OTP_MAX_ATTEMPTS'}.contains(error.code)) {
        // Code plus valable : un nouveau code est envoyé (la prochaine
        // vérification garde le code de parrainage choisi).
        setState(() => _verifying = false);
        _clearCode();
        await _resendCode(force: true, expired: true);
        return;
      }
      _showError(error);
      return;
    }
  }

  // ------------------------------------------------------------------ UI

  Widget _buildBox(int index, bool anyFocused) {
    final focused = _focusNodes[index].hasFocus;
    final filled = _controllers[index].text.isNotEmpty;

    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: color, width: width),
        );

    // Bordure orange pâle au repos (maquette 25), plus marquée quand la
    // saisie est active (maquette 26), pleine sur la case courante.
    final Color idle;
    if (_hasError) {
      idle = MooviColors2.danger;
    } else if (anyFocused || filled) {
      idle = MooviColors2.action.withValues(alpha: 0.75);
    } else {
      idle = MooviColors2.action.withValues(alpha: 0.22);
    }

    return SizedBox(
      height: 54,
      child: TextField(
        controller: _controllers[index],
        focusNode: _focusNodes[index],
        autofocus: index == 0,
        enabled: !_verifying,
        textAlign: TextAlign.center,
        textAlignVertical: TextAlignVertical.center,
        keyboardType: TextInputType.number,
        textInputAction: index == _codeLength - 1
            ? TextInputAction.done
            : TextInputAction.next,
        style: TextStyle(
          fontFamily: MooviText.family,
          fontSize: 22,
          fontWeight: FontWeight.w600,
          color: focused ? MooviColors2.action : MooviColors2.ink,
        ),
        autofillHints: index == 0 ? const [AutofillHints.oneTimeCode] : null,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        onChanged: (value) => _onChanged(index, value),
        onTap: () {
          // Sélectionne le contenu pour qu'une nouvelle saisie le remplace.
          _controllers[index].selection = TextSelection(
            baseOffset: 0,
            extentOffset: _controllers[index].text.length,
          );
        },
        decoration: InputDecoration(
          filled: true,
          fillColor: Colors.white,
          counterText: '',
          contentPadding: EdgeInsets.zero,
          border: border(idle, 1.2),
          enabledBorder: border(idle, 1.2),
          disabledBorder: border(idle, 1.2),
          focusedBorder: border(
              _hasError ? MooviColors2.danger : MooviColors2.action, 1.8),
        ),
      ),
    );
  }

  Widget _resendLink() {
    if (_verifying) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.4),
          ),
        ),
      );
    }
    final enabled = _canResend && !_resending;
    final label = _resending
        ? 'Envoi en cours…'
        : _canResend
            ? 'Renvoyer le code'
            : 'Renvoyer le code dans $_formattedTime';
    return Center(
      child: TextButton(
        onPressed: enabled ? _resendCode : null,
        style: TextButton.styleFrom(
          foregroundColor: MooviColors2.action,
          disabledForegroundColor: MooviColors2.textGrey,
          textStyle: const TextStyle(
            fontFamily: MooviText.family,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        child: Text(label),
      ),
    );
  }

  /// Code parti sur WhatsApp : « Recevoir plutôt le code par SMS », tout de
  /// suite (un nouveau code arrive par SMS, sans attendre le délai de
  /// renvoi).
  Widget _smsFallbackButton() {
    if (_verifying || !AuthService.instance.canSwitchOtpToSms) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: OutlinedButton.icon(
        key: const ValueKey('otp-sms-fallback'),
        onPressed: _resending ? null : () => _resendCode(toSms: true),
        icon: const Icon(Icons.sms_outlined, size: 20),
        label: const Text('Recevoir plutôt le code par SMS'),
        style: OutlinedButton.styleFrom(
          foregroundColor: MooviColors2.action,
          side: const BorderSide(color: MooviColors2.action, width: 1.2),
          minimumSize: const Size.fromHeight(48),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(
            fontFamily: MooviText.family,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final anyFocused = _focusNodes.any((f) => f.hasFocus);
    final fullNumber = '${widget.countryCode} ${widget.phoneNumber}';

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: MooviColors2.background,
        body: SafeArea(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 4),
                const Center(child: MooviLogo()),
                const SizedBox(height: 16),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: MooviHeader(title: 'Vérification du numéro'),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 20, 28, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Saisissez le code de vérification à $_codeLength '
                        'chiffres envoyé $_via à votre numéro de téléphone',
                        key: const ValueKey('otp-sent-via'),
                        style: MooviText.body.copyWith(
                          color: MooviColors2.action,
                          fontSize: 20,
                          fontWeight: FontWeight.w500,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        fullNumber,
                        style: MooviText.muted.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 28),
                      AutofillGroup(
                        child: Row(
                          children: [
                            for (int i = 0; i < _codeLength; i++) ...[
                              if (i > 0) const SizedBox(width: 8),
                              Expanded(child: _buildBox(i, anyFocused)),
                            ],
                          ],
                        ),
                      ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 200),
                        child: _hasError
                            ? Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: MooviText.muted.copyWith(
                                    color: MooviColors2.danger,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              )
                            : const SizedBox(width: double.infinity),
                      ),
                      const SizedBox(height: 18),
                      _resendLink(),
                      _smsFallbackButton(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Code de parrainage refusé : correction sur place, ou inscription sans
/// code de parrainage. Renvoie le code corrigé (en majuscules), ou une
/// chaîne vide pour continuer sans code.
class _ReferralFixDialog extends StatefulWidget {
  const _ReferralFixDialog({required this.message, required this.initialCode});

  /// Message de refus de l'API.
  final String message;

  /// Code refusé, prérempli pour être corrigé.
  final String initialCode;

  @override
  State<_ReferralFixDialog> createState() => _ReferralFixDialogState();
}

class _ReferralFixDialogState extends State<_ReferralFixDialog> {
  late final _controller = TextEditingController(text: widget.initialCode);

  String get _code => _controller.text.trim().toUpperCase();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_code.isNotEmpty) Navigator.pop(context, _code);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      title: const Text('Code de parrainage invalide'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${widget.message}\n\nCorrigez le code, ou créez votre compte '
              'sans code de parrainage. Le code reçu reste valable.'),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('referral-fix-field'),
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Code de parrainage',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, ''),
          child: const Text('Continuer sans code de parrainage'),
        ),
        TextButton(
          onPressed: _code.isEmpty ? null : _submit,
          child: const Text('Valider le code'),
        ),
      ],
    );
  }
}
