import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../data/models/models.dart';
import '../../state/app_state.dart';
import '../../widgets/common_widgets.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.initialRole = UserRole.admin});

  final UserRole initialRole;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  late UserRole _role;
  late TextEditingController _loginCtrl;
  late TextEditingController _pwdCtrl;
  bool _obscure = true;
  bool _rememberMe = true;
  String? _error;

  static const Map<UserRole, String> _defaultIds = {
    UserRole.admin: 'admin@peramman.com',
    UserRole.manager: 'M01_karthik',
    UserRole.collector: 'COL-M01-04',
  };

  @override
  void initState() {
    super.initState();
    _role = widget.initialRole;
    _loginCtrl = TextEditingController(text: _defaultIds[_role]);
    _pwdCtrl = TextEditingController(text: 'Peramman@123');
  }

  @override
  void dispose() {
    _loginCtrl.dispose();
    _pwdCtrl.dispose();
    super.dispose();
  }

  void _selectRole(UserRole role) {
    setState(() {
      _role = role;
      final currentText = _loginCtrl.text.trim();
      if (currentText.isEmpty || _defaultIds.values.contains(currentText)) {
        _loginCtrl.text = _defaultIds[role]!;
      }
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _error = null);
    final state = context.read<AppState>();
    final ok = await state.login(
      role: _role,
      loginId: _loginCtrl.text,
      password: _pwdCtrl.text,
      rememberMe: _rememberMe,
    );
    if (!mounted) return;
    if (!ok || !state.isAuthenticated) {
      setState(() => _error = state.errorMessage ?? 'Login failed');
      return;
    }
    final activeRole = state.currentRole ?? _role;
    final target = switch (activeRole) {
      UserRole.admin => AppRoutes.adminDashboard,
      UserRole.manager => AppRoutes.managerDashboard,
      UserRole.collector => AppRoutes.collectorDashboard,
    };
    Navigator.of(context).pushNamedAndRemoveUntil(target, (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    final isLoading = context.select<AppState, bool>((s) => s.isLoading);

    return Scaffold(
      backgroundColor: AppColors.surface,
      body: MobileFrame(
        child: SafeArea(
          bottom: false,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Bottom Wave & Parcels seamlessly feathered into page surface
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: AspectRatio(
                    aspectRatio: 1376 / 768,
                    child: FadedEdgeImage(
                      assetPath: 'assets/images/login_bg.png',
                      fit: BoxFit.fitWidth,
                      alignment: Alignment.bottomCenter,
                      fadeTopFraction: 0.34,
                    ),
                  ),
                ),
              ),

              SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(26, 30, 26, 175),
                child: Form(
                  key: _formKey,
                  child: Column(
                    children: [
                      // Brand Header
                      Text(
                        'PERAMMAN',
                        style: AppTypography.displayLgMobile(
                                color: AppColors.primary)
                            .copyWith(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'PARCEL SERVICE',
                        style: AppTypography.labelMd(color: AppColors.brandNavy)
                            .copyWith(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 2.2,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        'Welcome Back!',
                        style: AppTypography.headlineMd(
                                color: const Color(0xFF0047B3))
                            .copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Sign in to continue',
                        style: AppTypography.bodyMd(color: AppColors.primary)
                            .copyWith(fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(height: 22),

                      // Role Segmented Switch
                      RoleSegmentedSwitch(
                        selected: _role,
                        onChanged: _selectRole,
                      ),
                      const SizedBox(height: 20),

                      // Login ID Input
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(9999),
                          boxShadow: [
                            BoxShadow(
                              color:
                                  AppColors.brandNavy.withValues(alpha: 0.04),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: TextFormField(
                          controller: _loginCtrl,
                          style: AppTypography.bodyMd(color: AppColors.primary),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Enter Username / Login ID'
                              : null,
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: Colors.white,
                            hintText: _role == UserRole.admin
                                ? 'Username / Login ID'
                                : 'Email / Username',
                            prefixIcon: const Icon(Icons.person_outline,
                                color: AppColors.brandNavy),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 15),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(9999),
                              borderSide: const BorderSide(
                                  color: AppColors.outlineVariant),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(9999),
                              borderSide: const BorderSide(
                                  color: AppColors.outlineVariant),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(9999),
                              borderSide: const BorderSide(
                                  color: AppColors.primary, width: 1.5),
                            ),
                            errorBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(9999),
                              borderSide:
                                  const BorderSide(color: AppColors.danger),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Password Input
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(9999),
                          boxShadow: [
                            BoxShadow(
                              color:
                                  AppColors.brandNavy.withValues(alpha: 0.04),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: TextFormField(
                          controller: _pwdCtrl,
                          obscureText: _obscure,
                          style: AppTypography.bodyMd(color: AppColors.primary),
                          validator: (v) => (v == null || v.isEmpty)
                              ? 'Enter Password'
                              : null,
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: Colors.white,
                            hintText: 'Password',
                            prefixIcon: const Icon(Icons.lock_outline,
                                color: AppColors.brandNavy),
                            suffixIcon: IconButton(
                              onPressed: () =>
                                  setState(() => _obscure = !_obscure),
                              icon: Icon(
                                _obscure
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                color: AppColors.onSurfaceVariant,
                              ),
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 15),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(9999),
                              borderSide: const BorderSide(
                                  color: AppColors.outlineVariant),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(9999),
                              borderSide: const BorderSide(
                                  color: AppColors.outlineVariant),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(9999),
                              borderSide: const BorderSide(
                                  color: AppColors.primary, width: 1.5),
                            ),
                            errorBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(9999),
                              borderSide:
                                  const BorderSide(color: AppColors.danger),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Remember Me + Forgot Password
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: () =>
                                  setState(() => _rememberMe = !_rememberMe),
                              child: Row(
                                children: [
                                  Checkbox(
                                    value: _rememberMe,
                                    onChanged: (v) =>
                                        setState(() => _rememberMe = v ?? true),
                                    activeColor: AppColors.primary,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  Flexible(
                                    child: Text(
                                      'Remember Me',
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.bodySm(
                                              color: AppColors.primary)
                                          .copyWith(
                                              fontWeight: FontWeight.w500),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              Navigator.of(context).pushNamed(
                                AppRoutes.forgotPassword,
                                arguments: _role,
                              );
                            },
                            style: TextButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              visualDensity: VisualDensity.compact,
                            ),
                            child: Text(
                              'Forgot Password?',
                              style: AppTypography.labelMd(
                                  color: AppColors.primary),
                            ),
                          ),
                        ],
                      ),

                      if (_error != null) ...[
                        const SizedBox(height: 8),
                        InlineBanner(message: _error!, isError: true),
                      ],
                      const SizedBox(height: 14),

                      // Submit Pill Button
                      Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(9999),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primary.withValues(alpha: 0.30),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: ElevatedButton(
                          onPressed: isLoading ? null : _submit,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9999),
                            ),
                          ),
                          child: isLoading
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white),
                                )
                              : Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Container(
                                      width: 22,
                                      height: 22,
                                      decoration: const BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(Icons.arrow_forward,
                                          size: 14, color: AppColors.primary),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      'Login as ${_role.label}',
                                      style: AppTypography.labelLg(
                                          color: Colors.white),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                      const SizedBox(height: 18),

                      // OR Divider
                      Row(
                        children: [
                          const Expanded(
                              child: Divider(color: AppColors.outlineVariant)),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              'OR',
                              style: AppTypography.labelSm(
                                  color: AppColors.primary),
                            ),
                          ),
                          const Expanded(
                              child: Divider(color: AppColors.outlineVariant)),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // RBAC Notice
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.verified_user_outlined,
                              size: 18, color: AppColors.primary),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Role-Based Access • Admin Created Credentials',
                              style:
                                  AppTypography.bodySm(color: AppColors.primary)
                                      .copyWith(fontWeight: FontWeight.w500),
                            ),
                          ),
                        ],
                      ),
                    ],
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
