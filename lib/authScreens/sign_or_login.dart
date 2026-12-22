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
/// acceptation des conditions, « Continuer ». Le lien « Créer un compte »
/// passe en mode inscription (prénom obligatoire, nom facultatif).
///
/// « Continuer » lit d'abord les réglages de l'API (`GET /api/auth/config`) :
/// connexion directe par numéro seul si `phoneLoginWithoutOtp` vaut vrai
/// (temporaire, test fermé Play Store), sinon envoi d'un code SMS.
class Signorlogin extends StatefulWidget {
  const Signorlogin({super.key});

  @override
  State<Signorlogin> createState() => _SignorloginState();
}

class _SignorloginState extends State<Signorlogin> {
  final _phoneController = TextEditingController();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _referralController = TextEditingController();
  final _phoneFocus = FocusNode();
  final _referralFocus = FocusNode();

  /// Code de parrainage refusé par l'API (`INVALID_REFERRAL_CODE`), à la
  /// vérification du code SMS ou à la connexion sans code : message affiché
  /// sous le champ.
  String? _referralError;

  late final TapGestureRecognizer _termsTap = TapGestureRecognizer()
    ..onTap = () => _openLink(_termsUrl);
  late final TapGestureRecognizer _privacyTap = TapGestureRecognizer()
    ..onTap = () => _openLink(_privacyUrl);

  /// Pays sélectionné (par défaut [kDefaultCountry]).
  MooviCountry _country = kDefaultCountry;
  bool _signUp = false;

  /// L'utilisateur a choisi lui-même entre connexion et inscription.
  bool _modeChosen = false;
  bool _acceptedTerms = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    // Le message « numéro incomplet » n'apparaît qu'en quittant le champ.
    _phoneFocus.addListener(() {
      if (mounted) setState(() {});
    });
    _prefillInviteCode();
  }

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
    _referralFocus.dispose();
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

  int get _minDigits => _intlCountryOf(_country)?.minLength ?? 8;
  int get _maxDigits => _intlCountryOf(_country)?.maxLength ?? 10;

  /// Limite de saisie du pays choisi (voir [_NationalNumberFormatter]).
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
    final n = _nationalNumber.length;
    return n >= _minDigits && n <= _maxDigits;
  }

  bool get _canSubmit =>
      _acceptedTerms &&
      _phoneValid &&
      (!_signUp || _firstNameController.text.trim().isNotEmpty);

  String? get _phoneError {
    if (_phoneFocus.hasFocus || _phoneController.text.isEmpty || _phoneValid) {
      return null;
    }
    final expected = _minDigits == _maxDigits
        ? '$_maxDigits chiffres'
        : 'entre $_minDigits et $_maxDigits chiffres';
    final withZero =
        _country.trunkZero ? ' (${_maxDigits + 1} avec le 0 initial)' : '';
    return 'Le numéro doit comporter $expected$withZero.';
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
      _country = picked;
      // Un numéro déjà saisi est ramené à la longueur du nouveau pays.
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

  Future<void> _onContinue() async {
    if (_sending || !_canSubmit) return;
    FocusScope.of(context).unfocus();

    final national = _nationalNumber;
    final fullNumber = _country.dialCode + national;
    final firstName = _signUp ? _firstNameController.text.trim() : null;
    final lastName = _signUp ? _lastNameController.text.trim() : null;
    final referral =
        _signUp ? _referralController.text.trim().toUpperCase() : '';
    final referralCode = referral.isEmpty ? null : referral;

    setState(() => _sending = true);
    try {
      if (await _loginWithoutOtp(
          fullNumber, firstName, lastName, referralCode)) {
        // Connecté : l'AuthWrapper remplace cet écran par « Numéro de
        // téléphone vérifié » (maquette 27), qui demande le nom si besoin
        // puis ouvre l'accueil.
        if (mounted) setState(() => _sending = false);
        return;
      }
      // Envoi d'un code de vérification (POST /api/auth/otp/send).
      await AuthService.instance.sendOTP(fullNumber);
    } catch (e) {
      // Message de l'API (numéro invalide, trop de demandes, délai…) ou du
      // réseau : rien d'autre n'est envoyé.
      _showError(e);
      return;
    }

    if (!mounted) return;
    setState(() => _sending = false);
    // L'écran du code revient ici avec un message seulement si l'utilisateur
    // choisit de corriger un code de parrainage refusé.
    final referralError = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (context) => Otpverification(
          phoneNumber: national,
          countryCode: _country.dialCode,
          firstName: firstName,
          lastName: lastName,
          referralCode: referralCode,
        ),
      ),
    );
    if (!mounted || referralError == null) return;
    _showReferralError(referralError);
  }

  /// Connexion par numéro seul, sans code SMS (`POST /api/auth/phone-login`),
  /// si l'API l'annonce (`GET /api/auth/config`, `phoneLoginWithoutOtp`).
  ///
  /// Renvoie false pour passer au code SMS : réglage à faux, API sans la
  /// route (404), numéro déjà inscrit (409 `OTP_REQUIRED` : la connexion à un
  /// compte existant exige toujours le code) ou connexion sans code
  /// désactivée entre-temps sur le serveur (403 `PHONE_LOGIN_DISABLED`).
  /// Toute autre erreur (réseau, code de parrainage refusé…) est relancée.
  Future<bool> _loginWithoutOtp(String fullNumber, String? firstName,
      String? lastName, String? referralCode) async {
    final auth = AuthService.instance;
    if (await auth.resolveLoginFlow() != LoginFlow.withoutOtp) return false;
    try {
      await auth.phoneLogin(
        fullNumber,
        firstName: firstName,
        lastName: lastName,
        referralCode: referralCode,
        // Conditions cochées (obligatoire pour continuer).
        acceptTerms: true,
      );
      return true;
    } on ApiException catch (e) {
      // Compte déjà inscrit : code SMS obligatoire (le réglage reste valable
      // pour les nouveaux comptes, on le garde en mémoire).
      if (e.code == 'OTP_REQUIRED') return false;
      if (e.code != 'PHONE_LOGIN_DISABLED') rethrow;
      auth.clearAuthConfig();
      return false;
    }
  }

  /// Échec avant l'écran du code ou l'ouverture de la session. Un code de
  /// parrainage refusé (`INVALID_REFERRAL_CODE`, connexion sans code)
  /// s'affiche sous son champ ; les autres erreurs dans un bandeau.
  void _showError(Object error) {
    if (!mounted) return;
    final message = authErrorMessage(error);
    setState(() => _sending = false);
    if (error is ApiException && error.code == 'INVALID_REFERRAL_CODE') {
      _showReferralError(message);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// Message [message] sous le champ du code de parrainage, qui prend le
  /// focus (une fois réactivé, après la reconstruction).
  void _showReferralError(String message) {
    setState(() {
      _signUp = true;
      _referralError = message;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _referralFocus.requestFocus();
    });
  }

  // ------------------------------------------------------------------- UI

  static const _fieldText = TextStyle(
    fontFamily: MooviText.family,
    color: MooviColors2.ink,
    fontSize: 17,
    fontWeight: FontWeight.w500,
  );

  static const _boxRadius = BorderRadius.all(Radius.circular(8));

  /// Case à bordure grise (maquette 24), orange-rouge au focus ; rouge avec
  /// [errorText] en dessous en cas d'erreur.
  InputDecoration _boxDecoration(String hint, {String? errorText}) {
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
      errorText: errorText,
      errorMaxLines: 3,
      errorBorder: border(MooviColors2.danger, 1),
      focusedErrorBorder: border(MooviColors2.danger, 1.5),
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
          // de POST /api/auth/otp/verify ou, temporairement,
          // /api/auth/phone-login). Prérempli après une installation depuis
          // un lien d'invitation (InstallReferrer).
          TextField(
            controller: _referralController,
            focusNode: _referralFocus,
            enabled: !_sending,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.next,
            style: _fieldText,
            decoration: _boxDecoration('Code de parrainage (facultatif)',
                errorText: _referralError),
            onChanged: (_) {
              if (_referralError != null) {
                setState(() => _referralError = null);
              }
            },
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
              onSubmitted: (_) => _onContinue(),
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
                        MooviPrimaryButton(
                          label: _signUp ? 'Créer mon compte' : 'Continuer',
                          loading: _sending,
                          onPressed: _canSubmit ? _onContinue : null,
                        ),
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

/// Longueur du numéro national (après [FilteringTextInputFormatter.digitsOnly]) :
/// au plus [maxDigits] chiffres, un de plus seulement si le numéro commence
/// par le « 0 » national d'un pays qui en a un ([MooviCountry.trunkZero],
/// retiré à l'envoi). Un numéro collé ou proposé par le clavier avec son
/// indicatif (+212…, 00212…) est ramené au numéro national.
class _NationalNumberFormatter extends TextInputFormatter {
  _NationalNumberFormatter({required this.country, required this.maxDigits});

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

    final limit = _limitOf(value.text);
    if (value.text.length <= limit) return value;
    // Champ déjà plein : la frappe en trop est ignorée.
    final old = oldValue.text;
    if (old.length >= limit && old.length <= _limitOf(old)) return oldValue;
    // Sinon (collage, changement de pays) : on coupe la fin.
    final text = value.text.substring(0, limit);
    final selection = value.selection;
    return TextEditingValue(
      text: text,
      selection: selection.isValid
          ? TextSelection(
              baseOffset: selection.baseOffset.clamp(0, limit),
              extentOffset: selection.extentOffset.clamp(0, limit),
            )
          : TextSelection.collapsed(offset: limit),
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
