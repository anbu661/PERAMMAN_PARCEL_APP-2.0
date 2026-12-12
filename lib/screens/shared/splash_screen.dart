import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../data/models/models.dart';
import '../../state/app_state.dart';
import '../../widgets/common_widgets.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key, this.initialRole = UserRole.admin});

  final UserRole initialRole;

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;

    return Scaffold(
      backgroundColor: AppColors.surface,
      body: MobileFrame(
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
                    assetPath: 'assets/images/splash_bg.png',
                    fit: BoxFit.fitWidth,
                    alignment: Alignment.bottomCenter,
                    fadeTopFraction: 0.34,
                  ),
                ),
              ),
            ),

            Column(
              children: [
                // Top Hero Illustration blended seamlessly along the bottom curve
                Container(
                  width: double.infinity,
                  color: const Color(0xFFB5E0FF),
                  padding: EdgeInsets.only(top: topPad),
                  child: AspectRatio(
                    aspectRatio: 1344 / 756,
                    child: DecoratedBox(
                      decoration: const BoxDecoration(color: AppColors.surface),
                      child: FadedEdgeImage(
                        assetPath: 'assets/images/splash_hero.png',
                        fit: BoxFit.cover,
                        alignment: Alignment.bottomCenter,
                        fadeBottomFraction: 0.22,
                        errorBuilder: (_, __, ___) =>
                            const SplashHeroFallback(),
                      ),
                    ),
                  ),
                ),

                // Brand Title & Primary CTA (scroll-safe on compact Android/iOS screens)
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 6, 24, 115),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'PERAMMAN',
                            textAlign: TextAlign.center,
                            style: AppTypography.displayLg(
                                    color: AppColors.primary)
                                .copyWith(
                              fontSize: 34,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'PARCEL SERVICE',
                            textAlign: TextAlign.center,
                            style: AppTypography.titleMd(
                                    color: AppColors.brandNavy)
                                .copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 2.6,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Track • Manage • Deliver',
                            textAlign: TextAlign.center,
                            style:
                                AppTypography.bodyLg(color: AppColors.primary)
                                    .copyWith(
                              fontSize: 18,
                              fontWeight: FontWeight.w500,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                          const SizedBox(height: 30),
                          Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(9999),
                              boxShadow: [
                                BoxShadow(
                                  color:
                                      AppColors.primary.withValues(alpha: 0.30),
                                  blurRadius: 16,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: ElevatedButton(
                              onPressed: () {
                                final state = context.read<AppState>();
                                if (state.isAuthenticated) {
                                  final target = switch (state.currentRole!) {
                                    UserRole.admin => AppRoutes.adminDashboard,
                                    UserRole.manager =>
                                      AppRoutes.managerDashboard,
                                    UserRole.collector =>
                                      AppRoutes.collectorDashboard,
                                  };
                                  Navigator.of(context)
                                      .pushReplacementNamed(target);
                                  return;
                                }
                                Navigator.of(context).pushReplacementNamed(
                                  AppRoutes.login,
                                  arguments: initialRole,
                                );
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 48,
                                  vertical: 15,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(9999),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Get Started',
                                    style: AppTypography.labelLg(
                                        color: Colors.white),
                                  ),
                                  const SizedBox(width: 10),
                                  const Icon(Icons.arrow_forward, size: 18),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
