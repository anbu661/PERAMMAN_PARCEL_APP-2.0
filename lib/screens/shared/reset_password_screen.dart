import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../state/app_state.dart';
import '../../widgets/common_widgets.dart';

class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({
    super.key,
    required this.contact,
    this.initialOtp,
  });

  final String contact;
  final String? initialOtp;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _otpCtrl;
  final _pwdCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _done = false;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _otpCtrl = TextEditingController(text: widget.initialOtp ?? '');
  }

  @override
  void dispose() {
    _otpCtrl.dispose();
    _pwdCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    final err = await context.read<AppState>().resetPasswordForContact(
          contact: widget.contact,
          otp: _otpCtrl.text.trim(),
          newPassword: _pwdCtrl.text,
        );
    if (!mounted) return;
    setState(() {
      _submitting = false;
      if (err == null) {
        _done = true;
      } else {
        _error = err;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface,
      body: MobileFrame(
        child: Column(
          children: [
            CobaltHeader(
              title: 'Reset Password',
              onBack: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Form(
                  key: _formKey,
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.infoContainer,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.mark_email_read_outlined,
                                color: AppColors.onInfoContainer),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Enter the 6-digit verification code sent to ${widget.contact} and choose a new password.',
                                style: AppTypography.bodySm(
                                    color: AppColors.onInfoContainer),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      StitchCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Verification Code (OTP)',
                                style: AppTypography.labelMd(
                                    color: AppColors.brandNavy)),
                            const SizedBox(height: 6),
                            TextFormField(
                              controller: _otpCtrl,
                              maxLength: 6,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              style: AppTypography.monoMd(
                                      color: AppColors.brandNavy)
                                  .copyWith(letterSpacing: 6),
                              validator: (v) =>
                                  (v == null || v.trim().length != 6)
                                      ? 'Enter 6-digit code'
                                      : null,
                              decoration: const InputDecoration(
                                counterText: '',
                                hintText: '6-digit code',
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text('New Password',
                                style: AppTypography.labelMd(
                                    color: AppColors.brandNavy)),
                            const SizedBox(height: 6),
                            TextFormField(
                              controller: _pwdCtrl,
                              obscureText: true,
                              validator: (v) => (v == null || v.length < 8)
                                  ? 'Minimum 8 characters required'
                                  : null,
                              decoration: const InputDecoration(
                                hintText: 'Use strong password (min 8 chars)',
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text('Confirm New Password',
                                style: AppTypography.labelMd(
                                    color: AppColors.brandNavy)),
                            const SizedBox(height: 6),
                            TextFormField(
                              controller: _confirmCtrl,
                              obscureText: true,
                              validator: (v) => v != _pwdCtrl.text
                                  ? 'Passwords do not match'
                                  : null,
                              decoration: const InputDecoration(
                                hintText: 'Re-enter new password',
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 16),
                        InlineBanner(message: _error!, isError: true),
                      ],
                      if (_done) ...[
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: AppColors.successContainer,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            children: [
                              const Icon(Icons.check_circle,
                                  color: AppColors.onSuccessContainer,
                                  size: 28),
                              const SizedBox(height: 6),
                              Text(
                                'Password reset successfully!',
                                style: AppTypography.labelMd(
                                    color: AppColors.onSuccessContainer),
                              ),
                              const SizedBox(height: 10),
                              ElevatedButton(
                                onPressed: () => Navigator.of(context)
                                    .pushNamedAndRemoveUntil(
                                        AppRoutes.login, (_) => false),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primary,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(9999),
                                  ),
                                ),
                                child: const Text('Return to Login'),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      PrimaryButton(
                        label: 'Reset Password',
                        pill: true,
                        isLoading: _submitting,
                        onPressed: _submit,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
