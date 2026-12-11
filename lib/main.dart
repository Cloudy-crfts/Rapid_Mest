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

/// Global navigator key so the connection-request dialog can be shown from
/// anywhere in the app, even when no screen is actively listening.
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() {
  // STARTUP FIX: never block the first frame on permissions, database or
  // Bluetooth initialization. Previously everything was awaited here BEFORE
  // runApp(), so a pending permission dialog, a system "enable Bluetooth?"
  // prompt, a turned-off adapter or the ~4.5s native retry loop left users
  // staring at a black screen ("I open it and nothing happens").
  //
  // The app now paints the splash immediately; BootstrapScreen runs every
  // startup step asynchronously with visible progress and never gets stuck.
  runApp(const RapidMeshApp());
}

/// Request the runtime permissions needed for BLE scanning, advertising and
/// connecting over Bluetooth (Android 12+) plus legacy location on old Android.
Future<void> _requestBluetoothPermissions() async {
  try {
    await Permission.bluetoothScan.request();
    await Permission.bluetoothConnect.request();
    await Permission.bluetoothAdvertise.request();
    if (!await Permission.location.isGranted) {
      await Permission.location.request();
    }
  } catch (_) {
    // Permissions are surfaced again when the user starts a scan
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
          backgroundColor: Color(0xFF2D2D2D),
          contentTextStyle: const TextStyle(color: Color(0xFFFFFFFF)),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        
        // Scaffold Background Color
        scaffoldBackgroundColor: Color(0xFF121212),
      ),
      
      home: const BootstrapScreen(),
      
      // Named routes used by the UI
      routes: {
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

/// Splash / bootstrap screen.
///
/// Runs every startup step (permissions, database, profile, Bluetooth) AFTER
/// the first frame is on screen, with visible progress. On failure it shows
/// a readable error with Retry / Continue instead of hanging on a black
/// screen. Bluetooth being off is NOT fatal: the native layer
/// (RapidMeshNative.kt) now restarts itself when the adapter turns on.
class BootstrapScreen extends StatefulWidget {
  const BootstrapScreen({super.key});

  @override
  State<BootstrapScreen> createState() => _BootstrapScreenState();
}

class _BootstrapScreenState extends State<BootstrapScreen> {
  String _status = 'Starting…';
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Run after the first frame so the splash is painted immediately.
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  Future<void> _bootstrap() async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Requesting permissions…';
    });

    try {
      // 1. Runtime permissions (the "nearby devices" prompts on Android 12+).
      await _requestBluetoothPermissions();

      // 2. Local database + user profile.
      if (!mounted) return;
      setState(() => _status = 'Preparing your profile…');
      await AppDatabase.instance.database;
      await ProfileService.instance.load();

      // 3. Bluetooth: RFCOMM server + BLE advertising.
      //    Non-fatal on failure: if the adapter is off or a permission was
      //    denied the app still opens, and the native layer restarts itself
      //    the moment Bluetooth is turned on (adapter-state listener).
      if (!mounted) return;
      setState(() => _status = 'Starting Bluetooth…');
      await BluetoothService.instance.initialize();

      // 4. Global Accept/Reject dialogs for incoming connections.
      _setupConnectionRequestListener();

      _goHome();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.toString();
        });
      }
    }
  }

  void _goHome() {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const HomeScreen()),
    );
  }

  void _continueAnyway() {
    // Wire the listener even when startup failed: events only flow once
    // Bluetooth comes up, and the native layer auto-starts when the
    // adapter is switched on.
    _setupConnectionRequestListener();
    _goHome();
  }

  @override
  Widget build(BuildContext context) {
    const primary = Color(0xFF7B68EE);
    const secondary = Color(0xFF9370DB);
    const background = Color(0xFF121212);
    const surface = Color(0xFF1E1E1E);

    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Logo
                Container(
                  width: 84,
                  height: 84,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [primary, secondary],
                    ),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: const Icon(
                    Icons.hub_rounded,
                    color: Colors.white,
                    size: 44,
                  ),
                ),
                const SizedBox(height: 24),

                // App name
                Text(
                  'Rapid Mesh',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    foreground: Paint()
                      ..shader = const LinearGradient(
                        colors: [primary, secondary],
                      ).createShader(const Rect.fromLTWH(0, 0, 180, 40)),
                  ),
                ),
                const SizedBox(height: 48),

                if (_error == null) ...[
                  const SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      valueColor: AlwaysStoppedAnimation(primary),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    _status,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFAAAAAA),
                      fontSize: 14,
                    ),
                  ),
                ] else ...[
                  // Readable failure instead of a dead black screen.
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFF3D3D3D)),
                    ),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          color: Color(0xFFFF5252),
                          size: 36,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Startup problem',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '$_error\n\nBluetooth may be off or a permission was '
                          'denied. Retry, or continue and turn Bluetooth on '
                          'later - the app recovers automatically.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFFAAAAAA),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _busy ? null : _continueAnyway,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: primary,
                            side: const BorderSide(color: Color(0xFF3D3D3D)),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          child: const Text('Continue'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: _busy ? null : _bootstrap,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: primary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          child: _busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Retry'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
