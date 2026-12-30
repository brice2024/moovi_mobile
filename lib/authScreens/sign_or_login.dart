// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_intl_phone_field/countries.dart' as intl;
import 'package:moovi/theme/moovi_countries.dart';
import 'package:moovi/theme/moovi_tokens.dart';
import 'package:moovi/widgets/moovi_scaffold.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_client.dart';
import '../services/auth.dart';
import '../services/country_detection.dart';
import '../services/install_referrer.dart';
import 'otp_verification.dart';

const String _termsUrl = 'https://mooviride.com/terms';
const String _privacyUrl = 'https://mooviride.com/privacy-policy';

/// Message d'erreur des écrans de connexion (précise le cas TERMS_REQUIRED :
/// nouveau compte sans acceptation des conditions, 422).
String authErrorMessage(Object error) {
  if (error is ApiException && error.code == 'TERMS_REQUIRED') {
    return "Pour créer votre compte, acceptez les conditions d'utilisation "
        'et la politique de confidentialité.';
  }
  return errorMessage(error);
}

/// Écran de connexion / inscription (maquette 24) : indicatif + numéro,
/// acceptation des conditions, puis choix du canal du code. Le lien « Créer
/// un compte » passe en mode inscription (prénom obligatoire, nom
/// facultatif).
///
/// « Recevoir le code par WhatsApp » (bouton principal, quand l'API propose
/// WhatsApp : `GET /api/auth/config`) ou « Recevoir le code par SMS » envoie
/// un code (`POST /api/auth/otp/send`) puis ouvre l'écran du code : le code
/// est exigé pour toute connexion et inscription.
class Signorlogin extends StatefulWidget {
  const Signorlogin({super.key});

  /// Devine le pays de l'utilisateur pour présélectionner l'indicatif
  /// (remplacé dans les tests).
  @visibleForTesting
  static Future<MooviCountry?> Function() detectCountry = detectUserCountry;

  @override
  State<Signorlogin> createState() => _SignorloginState();
}

class _SignorloginState extends State<Signorlogin> {
  final _phoneController = TextEditingController();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _referralController = TextEditingController();
  final _phoneFocus = FocusNode();

  late final TapGestureRecognizer _termsTap = TapGestureRecognizer()
    ..onTap = () => _openLink(_termsUrl);
  late final TapGestureRecognizer _privacyTap = TapGestureRecognizer()
    ..onTap = () => _openLink(_privacyUrl);

  /// Pays sélectionné : pays deviné ([Signorlogin.detectCountry]), sinon
  /// [kDefaultCountry] (Gabon).
  MooviCountry _country = kDefaultCountry;

  /// L'utilisateur a choisi le pays lui-même : la détection n'y touche plus.
  bool _countryChosen = false;
  bool _signUp = false;

  /// L'utilisateur a choisi lui-même entre connexion et inscription.
  bool _modeChosen = false;
  bool _acceptedTerms = false;
  bool _sending = false;

  /// Canal du code en cours d'envoi (`whatsapp` ou `sms`).
  String? _sendingChannel;

  @override
  void initState() {
    super.initState();
    // Le message « numéro incomplet » n'apparaît qu'en quittant le champ.
    _phoneFocus.addListener(() {
      if (mounted) setState(() {});
    });
    _prefillInviteCode();
    _presetCountry();
    _loadOtpChannels();
  }

  /// Bouton « Recevoir le code par WhatsApp » seulement si l'API le propose.
  Future<void> _loadOtpChannels() async {
    await AuthService.instance.loadOtpChannels();
    if (mounted) setState(() {});
  }

  bool get _whatsappOffered =>
      AuthService.instance.otpChannels.contains('whatsapp');

  /// Application installée depuis un lien d'invitation (Google Play) et
  /// jamais connectée depuis : inscription proposée d'office, avec le code
  /// du parrain prérempli. Rien ne change si l'utilisateur a déjà choisi le
  /// mode ou commencé à saisir (la lecture peut prendre quelques secondes).
  Future<void> _prefillInviteCode() async {
    final referrer = InstallReferrer.instance;
    final code = await referrer.inviteCode();
    if (code == null || await referrer.wasUsed()) return;
    if (!mounted || _sending || _referralController.text.trim().isNotEmpty) {
      return;
    }
    setState(() {
      _referralController.text = code;
      if (!_modeChosen && _phoneController.text.isEmpty) _signUp = true;
    });
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _firstNameController.dispose();
    _lastNameController.dispose();
    _referralController.dispose();
    _phoneFocus.dispose();
    _termsTap.dispose();
    _privacyTap.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- Numéro

  /// Fiche du pays dans flutter_intl_phone_field (drapeau, longueurs).
  intl.Country? _intlCountryOf(MooviCountry c) {
    for (final country in intl.countries) {
      if (country.code == c.iso2) return country;
    }
    return null;
  }

  int get _minDigits =>
      _country.nationalDigits ?? _intlCountryOf(_country)?.minLength ?? 8;
  int get _maxDigits =>
      _country.nationalDigits ?? _intlCountryOf(_country)?.maxLength ?? 10;

  /// Saisie du numéro pour le pays choisi (voir [_NationalNumberFormatter]).
  _NationalNumberFormatter get _phoneFormatter =>
      _NationalNumberFormatter(country: _country, maxDigits: _maxDigits);

  /// Numéro national saisi ; le « 0 » national des pays qui en ont un
  /// (ex. « 06… » au Maroc) est retiré.
  String get _nationalNumber {
    final digits = _phoneController.text.replaceAll(RegExp(r'\D'), '');
    if (_country.trunkZero &&
        digits.length == _maxDigits + 1 &&
        digits.startsWith('0')) {
      return digits.substring(1);
    }
    return digits;
  }

  bool get _phoneValid {
    final national = _nationalNumber;
    // Gabon : un 0 initial resté après le retrait du 0 national (8 chiffres
    // commençant par 0) donnerait un numéro inexistant.
    if (_country.strictTrunkZero && national.startsWith('0')) return false;
    final n = national.length;
    return n >= _minDigits && n <= _maxDigits;
  }

  /// Plus de chiffres que n'en compte un numéro du pays choisi : souvent le
  /// numéro d'un autre pays saisi avec le mauvais indicatif (ex. numéro
  /// marocain 06… avec +241). Coupé, il pourrait désigner un inconnu.
  bool get _phoneTooLong => _nationalNumber.length > _maxDigits;

  bool get _canSubmit =>
      _acceptedTerms &&
      _phoneValid &&
      (!_signUp || _firstNameController.text.trim().isNotEmpty);

  String? get _phoneError {
    if (_phoneController.text.isEmpty || _phoneValid) return null;
    // Trop long : signalé dès la frappe (les 4 pays prennent « le »).
    if (_phoneTooLong) {
      return 'Ce numéro est trop long pour le ${_country.name} '
          '(${_country.dialCode}). Vérifiez le pays.';
    }
    // Incomplet : signalé seulement en quittant le champ.
    if (_phoneFocus.hasFocus) return null;
    final expected = _minDigits == _maxDigits
        ? '$_maxDigits chiffres'
        : 'entre $_minDigits et $_maxDigits chiffres';
    final withZero =
        _country.trunkZero ? ' (${_maxDigits + 1} avec le 0 initial)' : '';
    return 'Le numéro doit comporter $expected$withZero.';
  }

  /// Présélectionne le pays deviné, sauf si l'utilisateur a déjà choisi un
  /// pays ou commencé à saisir son numéro.
  Future<void> _presetCountry() async {
    MooviCountry? detected;
    try {
      detected = await Signorlogin.detectCountry();
    } catch (_) {
      return;
    }
    final country = detected;
    if (!mounted || country == null || _countryChosen) return;
    if (_phoneController.text.isNotEmpty) return;
    setState(() => _country = country);
  }

  Future<void> _pickCountry() async {
    if (_sending) return;
    final picked = await showModalBottomSheet<MooviCountry>(
      context: context,
      showDragHandle: true,
      builder: (context) => _CountrySheet(
        selected: _country,
        flagOf: (c) => _intlCountryOf(c)?.flag ?? '',
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _countryChosen = true;
      _country = picked;
      // Numéro déjà saisi gardé, sans l'indicatif du nouveau pays s'il y
      // figure ; trop long pour ce pays, il est signalé.
      _phoneController.value = _phoneFormatter.formatEditUpdate(
          TextEditingValue.empty, _phoneController.value);
    });
  }

  // -------------------------------------------------------------- Actions

  Future<void> _openLink(String url) async {
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened =
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!opened) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Impossible d'ouvrir le lien.")),
      );
    }
  }

  void _toggleMode() {
    if (_sending) return;
    setState(() {
      _modeChosen = true;
      _signUp = !_signUp;
    });
  }

  /// Envoie le code par [channel] (`whatsapp` ou `sms`) puis ouvre l'écran
  /// du code. WhatsApp refusé par l'API (numéro sans WhatsApp…) : le code
  /// part par SMS et l'écran du code l'indique.
  Future<void> _sendCode(String channel) async {
    if (_sending || !_canSubmit) return;
    FocusScope.of(context).unfocus();

    final national = _nationalNumber;
    final fullNumber = _country.dialCode + national;
    final firstName = _signUp ? _firstNameController.text.trim() : null;
    final lastName = _signUp ? _lastNameController.text.trim() : null;
    final referral =
        _signUp ? _referralController.text.trim().toUpperCase() : '';
    final referralCode = referral.isEmpty ? null : referral;

    setState(() {
      _sending = true;
      _sendingChannel = channel;
    });
    try {
      // Envoi d'un code de vérification (POST /api/auth/otp/send).
      await AuthService.instance.sendOTP(fullNumber, channel: channel);
    } catch (e) {
      // Message de l'API (numéro invalide, trop de demandes, délai…) ou du
      // réseau : rien d'autre n'est envoyé.
      _showError(e);
      return;
    }

    if (!mounted) return;
    setState(() => _sending = false);
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (context) => Otpverification(
          phoneNumber: national,
          countryCode: _country.dialCode,
          firstName: firstName,
          lastName: lastName,
          referralCode: referralCode,
          // Code de parrainage refusé puis corrigé (ou retiré) sur l'écran
          // du code : le champ le reflète si l'utilisateur revient ici.
          onReferralCodeChanged: (code) {
            if (mounted) _referralController.text = code ?? '';
          },
        ),
      ),
    );
  }

  /// Échec de l'envoi du code (numéro invalide, trop de demandes,
  /// réseau…) : message dans un bandeau, l'écran du code ne s'ouvre pas.
  void _showError(Object error) {
    if (!mounted) return;
    setState(() => _sending = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(authErrorMessage(error))),
    );
  }

  // ------------------------------------------------------------------- UI

  static const _fieldText = TextStyle(
    fontFamily: MooviText.family,
    color: MooviColors2.ink,
    fontSize: 17,
    fontWeight: FontWeight.w500,
  );

  static const _boxRadius = BorderRadius.all(Radius.circular(8));

  /// Case à bordure grise (maquette 24), orange-rouge au focus.
  InputDecoration _boxDecoration(String hint) {
    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
          borderRadius: _boxRadius,
          borderSide: BorderSide(color: color, width: width),
        );
    return InputDecoration(
      hintText: hint,
      hintStyle: _fieldText.copyWith(
        color: MooviColors2.textGrey.withValues(alpha: 0.7),
        fontWeight: FontWeight.w400,
        fontSize: 16,
      ),
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      border: border(MooviColors2.textGrey, 1),
      enabledBorder: border(MooviColors2.textGrey, 1),
      disabledBorder: border(MooviColors2.border, 1),
      focusedBorder: border(MooviColors2.action, 1.5),
    );
  }

  Widget _nameFields() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          TextField(
            controller: _firstNameController,
            enabled: !_sending,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.givenName],
            style: _fieldText,
            decoration: _boxDecoration('Prénom'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _lastNameController,
            enabled: !_sending,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.familyName],
            style: _fieldText,
            decoration: _boxDecoration('Nom (facultatif)'),
          ),
          const SizedBox(height: 12),
          // Code d'un parrain (« Invite 5 amis ») : la 1re course payée du
          // filleul compte pour la course gratuite du parrain (referralCode
          // de POST /api/auth/otp/verify). Prérempli après une installation
          // depuis un lien d'invitation (InstallReferrer).
          TextField(
            controller: _referralController,
            enabled: !_sending,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.next,
            style: _fieldText,
            decoration: _boxDecoration('Code de parrainage (facultatif)'),
          ),
        ],
      ),
    );
  }

  Widget _phoneRow() {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CountryBox(
            dialCode: _country.dialCode,
            enabled: !_sending,
            onTap: _pickCountry,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _phoneController,
              focusNode: _phoneFocus,
              enabled: !_sending,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.telephoneNumberNational],
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                _phoneFormatter,
              ],
              style: _fieldText,
              decoration: _boxDecoration('Numéro de téléphone'),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) =>
                  _sendCode(_whatsappOffered ? 'whatsapp' : 'sms'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _termsRow() {
    const base = TextStyle(
      fontFamily: MooviText.family,
      color: MooviColors2.ink,
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
      height: 1.4,
    );
    const link = TextStyle(
      color: MooviColors2.action,
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
      decorationColor: MooviColors2.action,
    );
    void toggle() {
      if (!_sending) setState(() => _acceptedTerms = !_acceptedTerms);
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: toggle,
      child: Row(
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: Checkbox(
              value: _acceptedTerms,
              onChanged: _sending ? null : (_) => toggle(),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                text: "J'accepte les ",
                children: [
                  TextSpan(
                    text: "conditions d'utilisation",
                    style: link,
                    recognizer: _termsTap,
                  ),
                  const TextSpan(text: ' et la '),
                  TextSpan(
                    text: 'politique de confidentialité',
                    style: link,
                    recognizer: _privacyTap,
                  ),
                ],
              ),
              style: base,
            ),
          ),
        ],
      ),
    );
  }

  /// « Recevoir le code par WhatsApp » en premier (quand l'API le propose),
  /// « Recevoir le code par SMS » en second choix.
  Widget _channelButtons() {
    VoidCallback? send(String channel) =>
        _canSubmit ? () => _sendCode(channel) : null;
    bool loading(String channel) => _sending && _sendingChannel == channel;
    const smsLabel = 'Recevoir le code par SMS';
    if (!_whatsappOffered) {
      return MooviPrimaryButton(
        key: const ValueKey('otp-channel-sms'),
        label: smsLabel,
        loading: loading('sms'),
        onPressed: send('sms'),
      );
    }
    final smsTap = send('sms');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MooviPrimaryButton(
          key: const ValueKey('otp-channel-whatsapp'),
          label: 'Recevoir le code par WhatsApp',
          loading: loading('whatsapp'),
          onPressed: send('whatsapp'),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 52,
          child: OutlinedButton.icon(
            key: const ValueKey('otp-channel-sms'),
            onPressed: smsTap == null ? null : (_sending ? () {} : smsTap),
            icon: loading('sms')
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  )
                : const Icon(Icons.sms_outlined, size: 20),
            label: const Text(smsLabel),
            style: OutlinedButton.styleFrom(
              foregroundColor: MooviColors2.action,
              disabledForegroundColor: MooviColors2.textGrey,
              side: BorderSide(
                color:
                    smsTap == null ? MooviColors2.border : MooviColors2.action,
                width: 1.2,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
              ),
              textStyle: MooviText.button.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }

  Widget _modeSwitch() {
    return Center(
      child: TextButton(
        onPressed: _sending ? null : _toggleMode,
        child: Text.rich(
          TextSpan(
            text:
                _signUp ? 'Déjà un compte ? ' : "Vous n'avez pas de compte ? ",
            style: const TextStyle(
              color: MooviColors2.action,
              fontWeight: FontWeight.w500,
            ),
            children: [
              TextSpan(
                text: _signUp ? 'Se connecter' : 'Créer un compte',
                style: const TextStyle(
                  color: MooviColors2.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          style: const TextStyle(fontFamily: MooviText.family, fontSize: 13.5),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phoneError = _phoneError;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: MooviColors2.background,
        body: SafeArea(
          child: CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 4),
                        const Center(child: MooviLogo()),
                        const Spacer(flex: 3),
                        const SizedBox(height: 24),
                        Text(
                          _signUp ? 'Créer un compte' : 'Entrez votre numéro',
                          textAlign: TextAlign.center,
                          style: MooviText.heading.copyWith(fontSize: 26),
                        ),
                        const SizedBox(height: 28),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOut,
                          alignment: Alignment.topCenter,
                          child: _signUp
                              ? _nameFields()
                              : const SizedBox(width: double.infinity),
                        ),
                        _phoneRow(),
                        if (phoneError != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6, left: 2),
                            child: Text(
                              phoneError,
                              style: MooviText.muted.copyWith(
                                color: MooviColors2.danger,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        const SizedBox(height: 18),
                        _termsRow(),
                        const SizedBox(height: 14),
                        _channelButtons(),
                        const SizedBox(height: 6),
                        _modeSwitch(),
                        const Spacer(flex: 4),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Numéro national (après [FilteringTextInputFormatter.digitsOnly]). Un
/// numéro collé ou proposé par le clavier avec l'indicatif du pays choisi
/// (+212…, 00212…) est ramené au numéro national. Les chiffres au-delà de
/// la longueur du pays ([maxDigits], un de plus avec le « 0 » national
/// d'un pays qui en a un) sont gardés : l'écran signale un numéro trop
/// long au lieu d'envoyer un numéro coupé. Au plus [maxLength] chiffres.
class _NationalNumberFormatter extends TextInputFormatter {
  _NationalNumberFormatter({required this.country, required this.maxDigits});

  /// Longueur maximale d'un numéro international (E.164).
  static const int maxLength = 15;

  final MooviCountry country;
  final int maxDigits;

  int _limitOf(String digits) =>
      country.trunkZero && digits.startsWith('0') ? maxDigits + 1 : maxDigits;

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    var value = newValue;
    final dial = country.dialCode.substring(1);
    for (final prefix in ['00$dial', dial]) {
      final text = value.text;
      if (text.length > _limitOf(text) && text.startsWith(prefix)) {
        final national = text.substring(prefix.length);
        value = TextEditingValue(
          text: national,
          selection: TextSelection.collapsed(offset: national.length),
        );
        break;
      }
    }

    const limit = maxLength;
    if (value.text.length <= limit) return value;
    // Champ plein (15 chiffres) : la frappe en trop est ignorée.
    if (oldValue.text.length >= limit) return oldValue;
    // Sinon (collage) : on coupe la fin.
    final text = value.text.substring(0, limit);
    final selection = value.selection;
    return TextEditingValue(
      text: text,
      selection: selection.isValid
          ? TextSelection(
              baseOffset: selection.baseOffset.clamp(0, limit),
              extentOffset: selection.extentOffset.clamp(0, limit),
            )
          : const TextSelection.collapsed(offset: limit),
    );
  }
}

/// Case de l'indicatif « +212 ▾ » (maquette 24) : ouvre la liste des pays
/// pris en charge.
class _CountryBox extends StatelessWidget {
  const _CountryBox({
    required this.dialCode,
    required this.enabled,
    required this.onTap,
  });

  final String dialCode;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Indicatif $dialCode, changer de pays',
      excludeSemantics: true,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          side: BorderSide(
            color: enabled ? MooviColors2.textGrey : MooviColors2.border,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.only(left: 12, right: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  dialCode,
                  style: const TextStyle(
                    fontFamily: MooviText.family,
                    color: MooviColors2.ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const Icon(
                  Icons.arrow_drop_down_rounded,
                  color: MooviColors2.ink,
                  size: 26,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Liste des pays où Moovi est ouvert ([kMooviCountries]).
class _CountrySheet extends StatelessWidget {
  const _CountrySheet({required this.selected, required this.flagOf});

  final MooviCountry selected;
  final String Function(MooviCountry) flagOf;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Choisissez votre pays', style: MooviText.heading),
            ),
            for (final country in kMooviCountries)
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(MooviShape.radiusSmall),
                ),
                selected: country.iso2 == selected.iso2,
                selectedTileColor: MooviColors2.peach,
                leading:
                    Text(flagOf(country), style: const TextStyle(fontSize: 24)),
                title: Text(
                  country.name,
                  style: MooviText.body.copyWith(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      country.dialCode,
                      style: MooviText.body.copyWith(
                        color: MooviColors2.textGrey,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (country.iso2 == selected.iso2) ...[
                      const SizedBox(width: 8),
                      const Icon(Icons.check_circle_rounded,
                          color: MooviColors2.action, size: 22),
                    ],
                  ],
                ),
                onTap: () => Navigator.pop(context, country),
              ),
          ],
        ),
      ),
    );
  }
}
