import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../data/models/models.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/services/otp_auth_api.dart';
import 'recovery_screen.dart';
import '../../l10n/app_localizations.dart';

class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});
  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(_showOnboarding);
  }

  Future<void> _showOnboarding() async {
    final storage = FlutterSecureStorage();
    try {
      if (await storage.read(key: 'littlesteps_onboarding_v1') == 'shown' ||
          !mounted)
        return;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (dialogContext) {
            final l = AppLocalizations.of(dialogContext);
            return AlertDialog(
              title: Text(l.text('onboardingTitle')),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('• ${l.text('onboardingLocalData')}'),
                    SizedBox(height: 9),
                    Text('• ${l.text('onboardingOffline')}'),
                    SizedBox(height: 9),
                    Text('• ${l.text('onboardingBackup')}'),
                    SizedBox(height: 12),
                    Text(l.text('onboardingDisclaimer')),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(l.text('skip')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(l.text('continue')),
                ),
              ],
            );
          },
        );
        await storage.write(key: 'littlesteps_onboarding_v1', value: 'shown');
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final state = ref.watch(appControllerProvider);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.topRight,
                    child: DropdownButton<String>(
                      value: state.language,
                      underline: const SizedBox.shrink(),
                      borderRadius: BorderRadius.circular(12),
                      items: const [
                        DropdownMenuItem(value: 'en', child: Text('English')),
                        DropdownMenuItem(value: 'hi', child: Text('हिन्दी')),
                        DropdownMenuItem(value: 'kn', child: Text('ಕನ್ನಡ')),
                        DropdownMenuItem(value: 'mr', child: Text('मराठी')),
                        DropdownMenuItem(value: 'ta', child: Text('தமிழ்')),
                        DropdownMenuItem(value: 'te', child: Text('తెలుగు')),
                      ],
                      onChanged: (value) {
                        if (value != null)
                          ref
                              .read(appControllerProvider.notifier)
                              .setWelcomeLanguage(value);
                      },
                    ),
                  ),
                  const SizedBox(height: 26),
                  const Center(child: _WelcomeMark()),
                  const SizedBox(height: 24),
                  Text(
                    l.text('appTitle'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 9),
                  Text(
                    l.text('tagline'),
                    textAlign: TextAlign.center,
                    style: Theme.of(
                      context,
                    ).textTheme.bodyLarge?.copyWith(color: AppTheme.muted),
                  ),
                  const SizedBox(height: 35),
                  _RoleButton(
                    icon: Icons.family_restroom_rounded,
                    label: l.text('parentLogin'),
                    onTap: () => _open(context, UserRole.parent, false),
                  ),
                  const SizedBox(height: 12),
                  _RoleButton(
                    icon: Icons.admin_panel_settings_outlined,
                    label: l.text('merchantLogin'),
                    outlined: true,
                    onTap: () => _open(context, UserRole.merchant, false),
                  ),
                  const SizedBox(height: 17),
                  TextButton.icon(
                    onPressed: () => _open(context, UserRole.parent, true),
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                    label: Text(l.text('createAccount')),
                  ),
                  const SizedBox(height: 25),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.offline_bolt_outlined,
                        size: 16,
                        color: AppTheme.green,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          l.text('privacy'),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: AppTheme.muted),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _open(BuildContext context, UserRole role, bool register) =>
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => AuthFormScreen(role: role, register: register),
        ),
      );
}

class AuthFormScreen extends ConsumerStatefulWidget {
  const AuthFormScreen({super.key, required this.role, this.register = false});
  final UserRole role;
  final bool register;
  @override
  ConsumerState<AuthFormScreen> createState() => _AuthFormScreenState();
}

class _AuthFormScreenState extends ConsumerState<AuthFormScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _phone = TextEditingController();
  final _otp = TextEditingController();
  final _childName = TextEditingController();
  DateTime? _childDob;
  String? _childGender;
  bool _registrationDateAttempted = false;
  bool _hide = true;
  bool _otpBusy = false;
  String? _verificationId;
  String? _registrationProof;
  String? _challengePhone;
  int _resendSeconds = 0;
  Timer? _resendTimer;
  String? _language;
  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    _phone.dispose();
    _otp.dispose();
    _childName.dispose();
    _resendTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final parent = widget.role == UserRole.parent;
    final state = ref.watch(appControllerProvider);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: Text(parent ? l.text('parentLogin') : l.text('merchantLogin')),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: _WelcomeMark(size: 58)),
                    const SizedBox(height: 19),
                    Text(
                      widget.register
                          ? l.text('createAccount')
                          : parent
                          ? l.text('parentLogin')
                          : l.text('merchantLogin'),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 7),
                    Text(
                      l.text('tagline'),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 27),
                    if (widget.register) ...[
                      _field(
                        _name,
                        l.text('fullName'),
                        Icons.person_outline_rounded,
                        validator: (v) => v == null || v.trim().isEmpty
                            ? l.text('pleaseEnterName')
                            : null,
                      ),
                      const SizedBox(height: 12),
                    ],
                    _field(
                      _email,
                      l.text('email'),
                      Icons.alternate_email_rounded,
                      keyboard: TextInputType.emailAddress,
                      validator: (v) =>
                          v == null ||
                              !RegExp(
                                r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                              ).hasMatch(v.trim())
                          ? l.text('invalidEmail')
                          : null,
                    ),
                    const SizedBox(height: 12),
                    _field(
                      _password,
                      l.text('password'),
                      Icons.lock_outline_rounded,
                      obscure: _hide,
                      suffix: IconButton(
                        onPressed: () => setState(() => _hide = !_hide),
                        icon: Icon(
                          _hide
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 19,
                        ),
                      ),
                      validator: (v) => v == null || v.length < 8
                          ? l.text('passwordTooShort')
                          : null,
                    ),
                    if (widget.register) ...[
                      const SizedBox(height: 12),
                      _field(
                        _confirm,
                        l.text('confirmPassword'),
                        Icons.lock_outline_rounded,
                        obscure: true,
                        validator: (v) => v != _password.text
                            ? l.text('passwordMismatch')
                            : null,
                      ),
                      const SizedBox(height: 12),
                      _field(
                        _phone,
                        l.text('phone'),
                        Icons.phone_outlined,
                        keyboard: TextInputType.phone,
                        onChanged: _onPhoneChanged,
                        validator: (v) {
                          return normalizeIndianPhone(v ?? '') == null
                              ? l.text('invalidPhone')
                              : null;
                        },
                      ),
                      const SizedBox(height: 8),
                      if (_registrationProof == null) ...[
                        OutlinedButton.icon(
                          onPressed: _otpBusy || _resendSeconds > 0
                              ? null
                              : _sendRegistrationOtp,
                          icon: const Icon(Icons.sms_outlined),
                          label: _otpBusy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(
                                  _verificationId == null
                                      ? l.text('sendOtp')
                                      : _resendSeconds > 0
                                      ? '${l.text('resendOtp')} (${_resendSeconds}s)'
                                      : l.text('resendOtp'),
                                ),
                        ),
                        if (_verificationId != null) ...[
                          const SizedBox(height: 8),
                          _field(
                            _otp,
                            l.text('enterOtp'),
                            Icons.password_rounded,
                            keyboard: TextInputType.number,
                            validator: (v) =>
                                v == null ||
                                    !RegExp(r'^\d{6}$').hasMatch(v.trim())
                                ? l.text('invalidOtp')
                                : null,
                          ),
                          const SizedBox(height: 8),
                          FilledButton.tonal(
                            onPressed: _otpBusy ? null : _verifyRegistrationOtp,
                            child: _otpBusy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(l.text('verifyOtp')),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          l.text('verifyPhoneBeforeRegister'),
                          style: Theme.of(context).textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      ] else ...[
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.verified_user_outlined),
                          title: Text(l.text('phoneVerified')),
                        ),
                      ],
                      const SizedBox(height: 12),
                      _field(
                        _childName,
                        l.text('childName'),
                        Icons.child_care_outlined,
                        validator: (v) => v == null || v.trim().isEmpty
                            ? l.text('enterChildName')
                            : null,
                      ),
                      const SizedBox(height: 12),
                      InkWell(
                        onTap: _pickChildDob,
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: l.text('dateOfBirth'),
                            prefixIcon: const Icon(Icons.calendar_month),
                            errorText:
                                _registrationDateAttempted && _childDob == null
                                ? l.text('chooseChildDob')
                                : null,
                          ),
                          child: Text(
                            _childDob == null
                                ? l.text('selectDate')
                                : MaterialLocalizations.of(
                                    context,
                                  ).formatMediumDate(_childDob!),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: _childGender,
                        decoration: InputDecoration(
                          labelText: l.text('gender'),
                          prefixIcon: const Icon(Icons.wc_outlined),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'male',
                            child: Text(l.text('male')),
                          ),
                          DropdownMenuItem(
                            value: 'female',
                            child: Text(l.text('female')),
                          ),
                          DropdownMenuItem(
                            value: 'other',
                            child: Text(l.text('other')),
                          ),
                        ],
                        validator: (v) =>
                            v == null ? l.text('chooseGender') : null,
                        onChanged: (v) => setState(() => _childGender = v),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: _language ?? state.language,
                        decoration: InputDecoration(
                          labelText: l.text('language'),
                          prefixIcon: const Icon(Icons.language_rounded),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'en', child: Text('English')),
                          DropdownMenuItem(value: 'hi', child: Text('हिन्दी')),
                          DropdownMenuItem(value: 'kn', child: Text('ಕನ್ನಡ')),
                          DropdownMenuItem(value: 'mr', child: Text('मराठी')),
                          DropdownMenuItem(value: 'ta', child: Text('தமிழ்')),
                          DropdownMenuItem(value: 'te', child: Text('తెలుగు')),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() => _language = v);
                          ref
                              .read(appControllerProvider.notifier)
                              .setWelcomeLanguage(v);
                        },
                      ),
                    ],
                    const SizedBox(height: 21),
                    FilledButton(
                      onPressed:
                          state.busy ||
                              (widget.register && _registrationProof == null)
                          ? null
                          : _submit,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: state.busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                widget.register
                                    ? l.text('register')
                                    : l.text('login'),
                              ),
                      ),
                    ),
                    if (parent) ...[
                      if (!widget.register)
                        TextButton(
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const RecoveryScreen(),
                            ),
                          ),
                          child: Text(l.text('forgotPassword')),
                        ),
                      const SizedBox(height: 13),
                      TextButton(
                        onPressed: () => Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (_) => AuthFormScreen(
                              role: UserRole.parent,
                              register: !widget.register,
                            ),
                          ),
                        ),
                        child: Text(
                          widget.register
                              ? l.text('parentLogin')
                              : l.text('createAccount'),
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

  Widget _field(
    TextEditingController controller,
    String label,
    IconData icon, {
    TextInputType? keyboard,
    bool obscure = false,
    Widget? suffix,
    String? Function(String?)? validator,
    bool required = true,
    ValueChanged<String>? onChanged,
  }) => TextFormField(
    controller: controller,
    keyboardType: keyboard,
    obscureText: obscure,
    onChanged: onChanged,
    validator: required ? validator : null,
    decoration: InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon),
      suffixIcon: suffix,
    ),
  );

  void _onPhoneChanged(String value) {
    final normalized = normalizeIndianPhone(value);
    if (_challengePhone != null && normalized != _challengePhone) {
      _resendTimer?.cancel();
      setState(() {
        _challengePhone = null;
        _verificationId = null;
        _registrationProof = null;
        _resendSeconds = 0;
        _otp.clear();
      });
    }
  }

  Future<void> _sendRegistrationOtp() async {
    final l = AppLocalizations.of(context);
    final normalized = normalizeIndianPhone(_phone.text);
    if (normalized == null) {
      _showOtpError(const OtpApiException('invalid_phone'));
      return;
    }
    setState(() => _otpBusy = true);
    try {
      if (await ref.read(authRepositoryProvider).hasParentPhone(normalized)) {
        throw const OtpApiException('account_exists');
      }
      final challenge = await ref
          .read(otpAuthApiProvider)
          .sendRegistrationOtp(normalized);
      if (!mounted) return;
      setState(() {
        _challengePhone = normalized;
        _verificationId = challenge.verificationId;
        _registrationProof = null;
        _otp.clear();
      });
      _startResendTimer(challenge.resendAfterSeconds);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l.text('otpSent'))));
    } on OtpApiException catch (e) {
      if (e.retryAfterSeconds != null) {
        _startResendTimer(e.retryAfterSeconds!);
      }
      _showOtpError(e);
    } catch (_) {
      _showOtpError(const OtpApiException('network_error'));
    } finally {
      if (mounted) setState(() => _otpBusy = false);
    }
  }

  Future<void> _verifyRegistrationOtp() async {
    final id = _verificationId;
    if (id == null) return;
    final otp = _otp.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(otp)) {
      _showOtpError(const OtpApiException('invalid_otp'));
      return;
    }
    setState(() => _otpBusy = true);
    try {
      final proof = await ref
          .read(otpAuthApiProvider)
          .verifyRegistrationOtp(id, otp);
      if (!mounted) return;
      _resendTimer?.cancel();
      setState(() {
        _registrationProof = proof;
        _verificationId = null;
        _resendSeconds = 0;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context).text('phoneVerified')),
        ),
      );
    } on OtpApiException catch (e) {
      _showOtpError(e);
    } catch (_) {
      _showOtpError(const OtpApiException('network_error'));
    } finally {
      if (mounted) setState(() => _otpBusy = false);
    }
  }

  void _startResendTimer(int seconds) {
    _resendTimer?.cancel();
    setState(() => _resendSeconds = seconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return timer.cancel();
      if (_resendSeconds <= 1) {
        timer.cancel();
        setState(() => _resendSeconds = 0);
      } else {
        setState(() => _resendSeconds--);
      }
    });
  }

  void _showOtpError(OtpApiException error) {
    if (!mounted) return;
    final l = AppLocalizations.of(context);
    final key = switch (error.code) {
      'invalid_phone' => 'invalidPhone',
      'account_exists' => 'accountExists',
      'invalid_otp' => 'invalidOtp',
      'otp_expired' || 'otp_invalid_reference' => 'otpExpired',
      'otp_already_used' => 'otpAlreadyUsed',
      'otp_attempts_exhausted' || 'otp_rate_limited' => 'otpMaxAttempts',
      'otp_wait_before_resending' => 'otpWaitResend',
      'phone_verification_required' => 'phoneVerificationRequired',
      'otp_not_configured' => 'otpNotConfigured',
      'otp_provider_unavailable' => 'otpProviderError',
      'network_error' => 'otpRegistrationNetworkError',
      _ => 'otpNetworkError',
    };
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(l.text(key))));
  }

  Future<void> _pickChildDob() async {
    final today = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(today.year - 1, today.month, today.day),
      firstDate: DateTime(1900),
      lastDate: today,
    );
    if (picked != null) setState(() => _childDob = picked);
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    if (widget.register && _childDob == null) {
      setState(() => _registrationDateAttempted = true);
      return;
    }
    final controller = ref.read(appControllerProvider.notifier);
    try {
      if (widget.register) {
        final proof = _registrationProof;
        if (proof == null) {
          _showOtpError(const OtpApiException('phone_verification_required'));
          return;
        }
        await controller.registerParent(
          name: _name.text,
          email: _email.text,
          password: _password.text,
          phone: _phone.text,
          registrationVerificationReference: proof,
          language: _language ?? ref.read(appControllerProvider).language,
          firstChildName: _childName.text,
          firstChildDob: _childDob!,
          firstChildGender: _childGender!,
        );
      } else if (widget.role == UserRole.parent) {
        await controller.parentLogin(_email.text, _password.text);
      } else {
        await controller.merchantLogin(_email.text, _password.text);
      }
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } on OtpApiException catch (e) {
      _showOtpError(e);
    } on AuthFailure catch (e) {
      if (mounted) {
        final l = AppLocalizations.of(context);
        final key = switch (e.message) {
          'Please enter your name.' => 'pleaseEnterName',
          'Please enter a valid email.' => 'invalidEmail',
          'Use a password with at least 8 characters.' => 'passwordTooShort',
          'Please enter a valid Indian mobile number.' => 'invalidPhone',
          'An account with that email already exists.' => 'accountExists',
          'An account with that phone number already exists.' =>
            'accountExists',
          'Email or password is incorrect.' => 'incorrectCredentials',
          'Admin sign-in is not configured.' => 'merchantNotInitialized',
          _ => null,
        };
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(key == null ? e.message : l.text(key))),
        );
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).text('signInRetry')),
          ),
        );
    }
  }
}

class _RoleButton extends StatelessWidget {
  const _RoleButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.outlined = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool outlined;
  @override
  Widget build(BuildContext context) => outlined
      ? OutlinedButton.icon(
          onPressed: onTap,
          icon: Icon(icon),
          label: Text(label),
        )
      : FilledButton.icon(
          onPressed: onTap,
          icon: Icon(icon),
          label: Text(label),
        );
}

class _WelcomeMark extends StatelessWidget {
  const _WelcomeMark({this.size = 76});
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: const Color(0xFFE8F2E8),
      borderRadius: BorderRadius.circular(size * .32),
    ),
    child: Icon(
      Icons.vaccines_rounded,
      size: size * .53,
      color: AppTheme.primary,
    ),
  );
}
