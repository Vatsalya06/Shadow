import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/auth/auth_controller.dart';
import '../core/session/session_controller.dart';
import '../features/auth/app_lock_setup_screen.dart';
import '../features/auth/lock_screen.dart';
import '../features/fake_call/fake_call_screen.dart';
import '../features/guardians/guardian_screen.dart';
import '../features/home/home_shell.dart';
import '../features/home/home_screen.dart';
import '../features/map/map_screen.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/safety/safety_checkin.dart';
import '../features/settings/cloud_backup_screen.dart';
import '../features/settings/cloud_recordings_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/sos/sos_screen.dart';
import '../features/sos/voice_sos_screen.dart';
import '../features/splash/splash_screen.dart';
import 'navigator_key.dart';
import 'routes.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(sessionControllerProvider, (_, _) => refresh.value++);
  ref.listen(authControllerProvider, (_, _) => refresh.value++);

  return GoRouter(
    navigatorKey: appNavigatorKey,
    initialLocation: SplashScreen.route,
    refreshListenable: refresh,
    redirect: (context, state) {
      final session = ref.read(sessionControllerProvider);
      final auth = ref.read(authControllerProvider);
      final location = state.matchedLocation;

      // Splash decides where to go by itself.
      if (location == SplashScreen.route) return null;

      if (!session.onboardingCompleted) {
        if (!location.startsWith(OnboardingScreen.route)) {
          return OnboardingScreen.route;
        }
        return null;
      }

      if (location.startsWith(OnboardingScreen.route)) {
        return HomeScreen.route;
      }

      if (auth.enabled && !auth.unlocked) {
        return location == LockScreen.route ? null : LockScreen.route;
      }

      if (location == LockScreen.route) {
        return HomeScreen.route;
      }

      return null;
    },
    routes: [
      GoRoute(
        path: SplashScreen.route,
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: OnboardingScreen.route,
        builder: (context, state) => const OnboardingScreen(),
      ),
      GoRoute(
        path: LockScreen.route,
        builder: (context, state) => const LockScreen(),
      ),
      GoRoute(
        path: AppRoutes.lockSetup,
        builder: (context, state) => const AppLockSetupScreen(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            HomeShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: HomeScreen.route,
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: MapScreen.route,
                builder: (context, state) => const MapScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.sos,
                builder: (context, state) => const SosScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: ProfileScreen.route,
                builder: (context, state) => const ProfileScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.checkin,
        builder: (context, state) => const SafetyCheckinScreen(),
      ),
      GoRoute(
        path: AppRoutes.voiceSos,
        builder: (context, state) => const VoiceSosScreen(),
      ),
      GoRoute(
        path: AppRoutes.guardians,
        builder: (context, state) => const GuardianScreen(),
      ),
      GoRoute(
        path: AppRoutes.fakeCall,
        builder: (context, state) => const FakeCallScreen(),
      ),
      GoRoute(
        path: SettingsScreen.route,
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: AppRoutes.cloudBackup,
        builder: (context, state) => const CloudBackupScreen(),
      ),
      GoRoute(
        path: AppRoutes.cloudRecordings,
        builder: (context, state) => const CloudRecordingsScreen(),
      ),
    ],
  );
});