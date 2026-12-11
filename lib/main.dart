import 'dart:async';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/chat_screen.dart';
import 'ui/screens/device_scan_screen.dart';
import 'ui/screens/settings_screen.dart';
import 'ui/widgets/connection_request_dialog.dart';
import 'ui/widgets/permission_dialog.dart';
import 'core/database/app_database.dart';
import 'core/bluetooth/bluetooth_service.dart';
import 'services/profile_service.dart';
import 'utils/logger.dart';

/// Global navigator key so the connection-request dialog can be shown from
/// anywhere in the app, even when no screen is actively listening.
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() {
  // CRITICAL FIX: runApp() is called IMMEDIATELY.
  //
  // Previously main() awaited permission dialogs, database init, profile
  // loading, Bluetooth initialization AND two blocking "turn on Bluetooth"
  // system dialogs - all BEFORE runApp(). Until every single one resolved,
  // no frame was ever rendered: the app sat on a black screen forever.
  // Now all of that happens inside SplashScreen._bootstrap(), after the UI
  // is already on screen, and every step is timeout-guarded so the app can
  // never hang on the launch screen again.
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RapidMeshApp());
}

/// Request the runtime permissions needed for BLE scanning, advertising and
/// connecting over Bluetooth (Android 12+) plus legacy location on old
/// Android.
///
/// The Android 12+ permissions are requested in a single batch so the user
/// sees one "Nearby devices" system dialog instead of three stacked ones.
Future<void> _requestBluetoothPermissions() async {
  try {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.bluetoothAdvertise,
    ].request().timeout(const Duration(seconds: 60));

    // Legacy devices gate BLE scan results behind location on Android 11-.
    final locationStatus = await Permission.location.status;
    if (!locationStatus.isGranted && !locationStatus.isPermanentlyDenied) {
      await Permission.location.request().timeout(const Duration(seconds: 60));
    }
  } catch (e) {
    // Permissions are surfaced again when the user starts a scan
    AppLogger.warn('Permission request interrupted: $e', 'Boot');
  }
}

/// Listens for real connection events and shows the global Accept/Reject
/// dialog (or a success snackbar) no matter which screen is open.
void _setupConnectionRequestListener() {
  final bt = BluetoothService.instance;
  bt.events.listen((event) {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;

    if (event is IncomingRequestEvent) {
      ConnectionRequestDialog.show(
        ctx,
        deviceName: event.name,
        address: event.address,
        onAccept: () => bt.acceptIncomingConnection(event.address),
        onReject: () => bt.rejectIncomingConnection(event.address),
      );
    } else if (event is FileTransferRequestEvent) {
      // Another device wants to send us a file - ask before accepting.
      FilePermissionDialog.show(
        context: ctx,
        senderName: bt.getConnectionInfo(event.address)?.remoteName ?? 'Device',
        fileName: event.fileName,
        fileSize: event.fileSize,
        mimeType: event.mimeType,
      ).then((accepted) {
        if (accepted == true) {
          bt.fileTransfers.acceptIncoming(event.transferId);
        } else {
          bt.fileTransfers.rejectIncoming(event.transferId);
        }
      });
    } else if (event is FileTransferCompletedEvent && !event.outgoing) {
      // Show a quick toast when a file has finished arriving.
      final msg = event.success
          ? '✓ Received ${event.fileName}'
          : '✗ ${event.fileName}: ${event.error ?? 'failed'}';
      final messenger = ScaffoldMessenger.maybeOf(ctx);
      if (messenger != null) {
        messenger.showSnackBar(SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ));
      }
    } else if (event is ConnectionEstablishedEvent) {
      final navigator = navigatorKey.currentState;
      final currentRoute = ModalRoute.of(ctx)?.settings.name;
      final scanScreenOpen = currentRoute == '/scan' || currentRoute == '/chat';

      if (navigator != null && !scanScreenOpen) {
        // We are not on the scan screen: open the chat directly (e.g. the
        // other phone accepted while we were on the home screen).
        navigator.pushNamed(
          '/chat',
          arguments: {'name': event.name, 'address': event.address},
        );
      } else {
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(
            content: Text('✓ Connected to ${event.name}'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: Colors.green.shade600,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  });
}

class RapidMeshApp extends StatelessWidget {
  const RapidMeshApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Rapid Mesh',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      
      // Dark Theme - Instagram Style (Color Scheme B)
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        
        // Color Scheme B - Material Dark + Slate Blue
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF7B68EE),           // Medium Slate Blue - Sent bubbles, primary actions
          onPrimary: Color(0xFFFFFFFF),          // White text on primary
          secondary: Color(0xFF9370DB),          // Medium Purple - Accents, highlights
          onSecondary: Color(0xFF000000),        // Black text on secondary
          surface: Color(0xFF1E1E1E),            // Charcoal - Cards, surfaces
          onSurface: Color(0xFFFFFFFF),          // White text on surface
          error: Color(0xFFFF5252),              // Red for errors
          onError: Color(0xFFFFFFFF),
          background: Color(0xFF121212),         // Material Dark background
          onBackground: Color(0xFFFFFFFF),       // White text on background
          
          // Tertiary colors for variety
          tertiary: Color(0xFF2D2D2D),           // Dark gray for received bubbles
          outline: Color(0xFF3D3D3D),            // Borders, dividers
          outlineVariant: Color(0xFF2A2A2A),     // Subtle dividers
          surfaceContainerHighest: Color(0xFF252525), // Elevated surfaces
          inverseSurface: Color(0xFF7B68EE),     // Inverse background
          inversePrimary: Color(0xFF000000),     // Text on inverse
        ),
        
        // App Bar Theme
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF121212),
          foregroundColor: Color(0xFFFFFFFF),
          elevation: 0,
          centerTitle: true,
          iconTheme: IconThemeData(color: Color(0xFFFFFFFF)),
          titleTextStyle: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
        
        // Card Theme
        cardTheme: CardThemeData(
          color: const Color(0xFF1E1E1E),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        
        // Input Decoration Theme
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF1E1E1E),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: const BorderSide(color: Color(0xFF3D3D3D)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: const BorderSide(color: Color(0xFF7B68EE), width: 2),
          ),
          hintStyle: const TextStyle(color: Color(0xFF666666)),
        ),
        
        // Bottom Navigation Theme
        bottomNavigationBarTheme: const BottomNavigationBarThemeData(
          backgroundColor: Color(0xFF121212),
          selectedItemColor: Color(0xFF7B68EE),
          unselectedItemColor: Color(0xFF666666),
          type: BottomNavigationBarType.fixed,
          elevation: 8,
        ),
        
        // Dialog Theme
        dialogTheme: DialogThemeData(
          backgroundColor: const Color(0xFF1E1E1E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          titleTextStyle: const TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
        
        // SnackBar Theme
        snackBarTheme: SnackBarThemeData(
          backgroundColor: const Color(0xFF2D2D2D),
          contentTextStyle: const TextStyle(color: Color(0xFFFFFFFF)),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        
        // Scaffold Background Color
        scaffoldBackgroundColor: const Color(0xFF121212),
      ),
      
      // The splash screen renders immediately and runs all startup work
      // (permissions, database, profile, Bluetooth) with timeout guards,
      // then hands off to the home screen. The user always sees the UI.
      home: const SplashScreen(),
      
      // Named routes used by the UI
      routes: {
        '/home': (context) => const HomeScreen(),
        '/scan': (context) => const DeviceScanScreen(),
        '/settings': (context) => const SettingsScreen(),
        '/chat': (context) {
          final args = ModalRoute.of(context)?.settings.arguments;
          if (args is Map) {
            return ChatScreen(
              deviceName: (args['name'] as String?) ?? 'Device',
              deviceAddress: args['address'] as String?,
            );
          }
          return ChatScreen(deviceName: (args as String?) ?? 'Device');
        },
      },
    );
  }
}

/// Branded launch screen shown the instant the app starts.
///
/// Runs the whole bootstrap sequence in the background (each step guarded
/// by a timeout) while the user already sees the app UI. Always ends on the
/// home screen - worst case within 15 seconds, never on a black screen.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  String _status = 'Starting…';
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    // Bootstrap only after the first frame is on screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_bootstrap());
    });
  }

  Future<void> _bootstrap() async {
    // Hard cap: no matter what stalls, the app opens within 15 seconds.
    final failSafe = Timer(const Duration(seconds: 15), _finish);

    try {
      _setStatus('Requesting permissions…');
      await _requestBluetoothPermissions();

      _setStatus('Preparing storage…');
      try {
        await AppDatabase.instance.database
            .timeout(const Duration(seconds: 10));
      } catch (e) {
        AppLogger.error('Database init did not complete in time', 'Boot', e);
      }

      try {
        await ProfileService.instance.load()
            .timeout(const Duration(seconds: 5));
      } catch (e) {
        AppLogger.error('Profile load did not complete in time', 'Boot', e);
      }

      // Wire up the global dialog listener BEFORE the Bluetooth layer
      // starts so no incoming event is ever missed.
      _setupConnectionRequestListener();

      _setStatus('Starting Bluetooth…');
      try {
        await BluetoothService.instance.initialize()
            .timeout(const Duration(seconds: 12));
      } catch (e) {
        AppLogger.error('Bluetooth init did not complete in time', 'Boot', e);
      }
    } finally {
      failSafe.cancel();
      _finish();
    }
  }

  void _finish() {
    if (_finished || !mounted) return;
    _finished = true;
    Navigator.of(context).pushReplacementNamed('/home');
  }

  void _setStatus(String status) {
    if (mounted) setState(() => _status = status);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [Color(0xFF2A1E5E), Color(0xFF1A1A2E), Color(0xFF121212)],
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF7B68EE), Color(0xFF9370DB)],
                  ),
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF7B68EE).withOpacity(0.35),
                      blurRadius: 40,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.hub_rounded,
                  color: Colors.white,
                  size: 46,
                ),
              ),
              const SizedBox(height: 24),
              const Text(
                'Rapid Mesh',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Offline P2P messenger',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.5),
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 48),
              const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF7B68EE)),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                _status,
                style: TextStyle(
                  color: Colors.white.withOpacity(0.4),
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
