// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:moovi/theme/app_theme.dart';
import 'services/auth.dart';
import 'services/driver_presence.dart';
import 'services/local_notifications.dart';
import 'services/messaging_service.dart';
import 'services/push_service.dart';
import 'services/realtime_service.dart';
import 'splash/splash_screen.dart';
import 'widgets/in_app_notifications.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Future.wait([
    // Firebase sert uniquement aux notifications push (FCM).
    PushService.instance.initFirebase(),
    // Restaure la session JWT enregistrée (remplace la persistance Firebase Auth).
    AuthService.instance.restoreSession(),
  ]);
  // Connexion Socket.IO à l'API (ouverte/fermée selon la session).
  RealtimeService.instance.init();
  MessagingService.instance.init();
  InAppNotifications.instance.init();
  await LocalNotifications.instance.init();
  // Jeton FCM enregistré auprès de l'API une fois connecté.
  PushService.instance.init();
  // Disponibilité chauffeur utilisable depuis tout l'écran (pas seulement
  // l'espace chauffeur).
  DriverPresence.instance.init();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // This widgets is the root of your application.
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Moovi',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: InAppNotifications.instance.messengerKey,
      navigatorKey: InAppNotifications.instance.navigatorKey,
      theme: AppTheme.lightTheme,
      // Splash animé (maquettes 1-4), puis AuthWrapper.
      home: const SplashScreen(),
    );
  }
}
