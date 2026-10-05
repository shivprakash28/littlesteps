import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/services/otp_auth_api.dart';
import '../../l10n/app_localizations.dart';

class RecoveryScreen extends ConsumerStatefulWidget {
  const RecoveryScreen({super.key});

  @override
  ConsumerState<RecoveryScreen> createState() => _RecoveryScreenState();
}

class _RecoveryScreenState extends ConsumerState<RecoveryScreen> {
  final _phone = TextEditingController();
  final _otp = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _verificationId;
  String? _resetReference;
  String? _challengePhone;
  int _resendSeconds = 0;
  Timer? _resendTimer;

  @override
  void dispose() {
    _phone.dispose();
    _otp.dispose();
    _password.dispose();
    _confirm.dispose();
    _resendTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l.text('recoverAccount'))),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l.text('resetWithPhoneOtpHelp'),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    onChanged: _onPhoneChanged,
                    decoration: InputDecoration(
                      labelText: l.text('phone'),
                      prefixIcon: const Icon(Icons.phone_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_resetReference == null)
                    OutlinedButton.icon(
                      onPressed: _busy || _resendSeconds > 0 ? null : _sendOtp,
                      icon: const Icon(Icons.sms_outlined),
                      label: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              _verificationId == null
                                  ? l.text('sendOtp')
                                  : _resendSeconds > 0
                                  ? '${l.text('resendOtp')} (${_resendSeconds}s)'
                                  : l.text('resendOtp'),
                            ),
                    ),
                  if (_verificationId != null && _resetReference == null) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _otp,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: InputDecoration(
                        labelText: l.text('enterOtp'),
                        prefixIcon: const Icon(Icons.password_rounded),
                      ),
                    ),
                    FilledButton.tonal(
                      onPressed: _busy ? null : _verifyOtp,
                      child: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(l.text('verifyOtp')),
                    ),
                  ],
                  if (_resetReference != null) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _password,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: l.text('newPassword'),
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _confirm,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: l.text('confirmPassword'),
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _busy ? null : _resetPassword,
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(l.text('resetPassword')),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _onPhoneChanged(String value) {
    final phone = normalizeIndianPhone(value);
    if (_challengePhone != null && phone != _challengePhone) {
      _resendTimer?.cancel();
      setState(() {
        _challengePhone = null;
        _verificationId = null;
        _resetReference = null;
        _resendSeconds = 0;
        _otp.clear();
      });
    }
  }

  Future<void> _sendOtp() async {
    final phone = normalizeIndianPhone(_phone.text);
    if (phone == null) {
      _showError(const OtpApiException('invalid_phone'));
      return;
    }
    setState(() => _busy = true);
    try {
      final accountExists = await ref
          .read(authRepositoryProvider)
          .hasParentPhone(phone);
      if (!accountExists) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                AppLocalizations.of(context).text('resetOtpSentGeneric'),
              ),
            ),
          );
        }
        return;
      }
      final challenge = await ref.read(otpAuthApiProvider).sendResetOtp(phone);
      if (!mounted) return;
      setState(() {
        _challengePhone = phone;
        _verificationId = challenge.verificationId;
        _resetReference = null;
        _otp.clear();
      });
      _startResendTimer(challenge.resendAfterSeconds);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context).text('resetOtpSentGeneric'),
          ),
        ),
      );
    } on OtpApiException catch (error) {
      if (error.retryAfterSeconds != null) {
        _startResendTimer(error.retryAfterSeconds!);
      }
      _showError(error);
    } catch (_) {
      _showError(const OtpApiException('network_error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyOtp() async {
    final id = _verificationId;
    if (id == null) return;
    if (!RegExp(r'^\d{6}$').hasMatch(_otp.text.trim())) {
      _showError(const OtpApiException('invalid_otp'));
      return;
    }
    setState(() => _busy = true);
    try {
      final reference = await ref
          .read(otpAuthApiProvider)
          .verifyResetOtp(id, _otp.text.trim());
      if (!mounted) return;
      _resendTimer?.cancel();
      setState(() {
        _verificationId = null;
        _resetReference = reference;
        _resendSeconds = 0;
      });
    } on OtpApiException catch (error) {
      _showError(error);
    } catch (_) {
      _showError(const OtpApiException('network_error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetPassword() async {
    final reference = _resetReference;
    if (reference == null) return;
    final l = AppLocalizations.of(context);
    if (_password.text.length < 8 || _password.text != _confirm.text) {
      _showMessage(l.text('passwordMismatchOrShort'));
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(authRepositoryProvider)
          .recoverParentPasswordByPhone(
            phone: _phone.text,
            resetVerificationReference: reference,
            newPassword: _password.text,
          );
      if (!mounted) return;
      _showMessage(l.text('passwordUpdated'));
      Navigator.pop(context);
    } on OtpApiException catch (error) {
      _showError(error);
    } on AuthFailure catch (_) {
      _showMessage(l.text('resetAccountNotFound'));
    } catch (_) {
      _showError(const OtpApiException('network_error'));
    } finally {
      if (mounted) setState(() => _busy = false);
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

  void _showError(OtpApiException error) {
    final l = AppLocalizations.of(context);
    final key = switch (error.code) {
      'invalid_phone' => 'invalidPhone',
      'invalid_otp' => 'invalidOtp',
      'otp_expired' || 'otp_invalid_reference' => 'otpExpired',
      'otp_already_used' => 'otpAlreadyUsed',
      'password_reset_verification_required' => 'otpExpired',
      'otp_attempts_exhausted' || 'otp_rate_limited' => 'otpMaxAttempts',
      'otp_wait_before_resending' => 'otpWaitResend',
      'otp_not_configured' => 'otpNotConfigured',
      'otp_provider_unavailable' => 'otpProviderError',
      'network_error' => 'otpResetNetworkError',
      _ => 'otpResetNetworkError',
    };
    _showMessage(l.text(key));
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
