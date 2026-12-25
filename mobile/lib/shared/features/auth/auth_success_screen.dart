import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/config/app_config.dart';
import '../../providers/auth_provider.dart';
import '../../../core/theme/app_theme.dart';

/// Bridge screen after any new account creation.
/// Shows a brief loading animation and routes either to the mandatory
/// 18+ DOB & legal consent screen (after Google signup) or home/onboarding.
class AuthSuccessScreen extends StatefulWidget {
  const AuthSuccessScreen({super.key});

  @override
  State<AuthSuccessScreen> createState() => _AuthSuccessScreenState();
}

class _AuthSuccessScreenState extends State<AuthSuccessScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600));
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _ctrl.forward();
    _startFlow();
  }

  Future<void> _startFlow() async {
    final auth = context.read<AuthProvider>();

    // If navigated here via googleAuthPending, the API call is still in-flight.
    // Wait for it to settle before proceeding.
    if (auth.isLoading) {
      final completer = Completer<void>();
      void onChanged() {
        if (!auth.isLoading && !completer.isCompleted) completer.complete();
      }
      auth.addListener(onChanged);
      // Guard: may have already finished between the check and addListener.
      if (!auth.isLoading && !completer.isCompleted) completer.complete();
      try {
        await completer.future.timeout(const Duration(seconds: 65));
      } on TimeoutException catch (_) {}
      auth.removeListener(onChanged);
    }

    if (!mounted) return;

    // Auth failed — redirect guard navigates to /login; show error and bail.
    if (auth.status != AuthStatus.authenticated &&
        !auth.requiresGoogleAgeConsent) {
      if (auth.error != null) {
        // ignore: use_build_context_synchronously
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(auth.error!)),
        );
      }
      return;
    }

    // Brief pause so the fade-in animation is visible.
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;

    auth.clearPendingSuccessScreen();
    if (!mounted) return;
    if (auth.requiresGoogleAgeConsent) {
      context.go('/google-consent');
      return;
    }
    if (AppConfig.isPartnerApp && auth.user != null) {
      if (auth.user!.isPartnerOnboardingPending ||
          auth.user!.isPartnerOnboardingRejected) {
        context.go('/partner-verification-pending',
            extra: auth.user!.partnerCategory ?? 'Partner');
        return;
      }
      if (!auth.user!.isPartnerOnboardingVerified) {
        context.go('/partner-onboarding');
        return;
      }
    }
    // ignore: use_build_context_synchronously
    context.go('/home');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final firstName = auth.user?.name.trim().split(' ').first ?? '';
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: FadeTransition(
        opacity: _fade,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset('assets/images/logo.png', height: 110),
              const SizedBox(height: 28),
              Text(
                firstName.isNotEmpty ? 'Welcome, $firstName! 🎉' : 'Welcome! 🎉',
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1E293B),
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                auth.isLoading
                    ? 'Connecting to your account…'
                    : 'Setting up your account…',
                style:
                    const TextStyle(fontSize: 14, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 32),
              const SizedBox(
                width: 36,
                height: 36,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  valueColor:
                      AlwaysStoppedAnimation<Color>(AppColors.primary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
