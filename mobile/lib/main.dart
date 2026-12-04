import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'models/app_view_state.dart';
import 'models/device_status.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'services/library_counts.dart';
import 'services/memory/memories_controller.dart';
import 'screens/chat_screen.dart';
import 'screens/echo_device_screen.dart';
import 'screens/navigation.dart';
import 'screens/onboarding/onboarding_screen.dart';
import 'screens/account_sheet.dart';
import 'screens/tasks_screen.dart';
import 'services/api/api_service.dart';
import 'services/app/spoken_language.dart';
import 'services/api/build_defaults.dart';
import 'services/app/app_controller.dart';
import 'services/app/app_lifecycle_coordinator.dart';
import 'services/app/app_runtime.dart';
import 'services/device/ble_service.dart';
import 'services/device/device_ble_port.dart';
import 'services/device/device_controller.dart';
import 'services/device/device_identity_store.dart';
import 'services/onboarding/onboarding_adapters.dart';
import 'services/onboarding/first_result_watcher.dart';
import 'services/onboarding/onboarding_controller.dart';
import 'services/onboarding/onboarding_permissions_service.dart';
import 'services/app/network_policy.dart';
import 'services/app/notification_service.dart';
import 'services/app/session_controller.dart';
import 'theme/app_theme.dart';
import 'widgets/echo_app_shell.dart';
import 'widgets/account_button.dart';
import 'widgets/device_pill.dart';
import 'widgets/person_request_listener.dart';
import 'widgets/tasks_request_listener.dart';

late AppLifecycleCoordinator appLifecycleCoordinator;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Archivo (SIL Open Font License), listed in About → Licenses
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/fonts/OFL-Archivo.txt');
    yield LicenseEntryWithLineBreaks(const ['Archivo'], license);
  });
  appLifecycleCoordinator = await AppLifecycleCoordinator.create();
  AppRuntime.initialize(appLifecycleCoordinator);
  bleService = appLifecycleCoordinator.bleService;
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const EchoApp());
}

class EchoApp extends StatelessWidget {
  const EchoApp({
    this.appController,
    this.deviceController,
    this.sessionController,
    this.networkPolicy,
    this.preferences,
    this.segmentUploadedStream,
    this.onboardingControllerFactory,
    super.key,
  });

  final AppController? appController;
  final DeviceController? deviceController;
  final SessionController? sessionController;
  final NetworkPolicy? networkPolicy;
  final SharedPreferences? preferences;
  final Stream<Object?>? segmentUploadedStream;
  final OnboardingController Function()? onboardingControllerFactory;

  @override
  Widget build(BuildContext context) {
    final coordinator = appController == null ? appLifecycleCoordinator : null;
    final controller = appController ?? coordinator!.appController;
    final shellDeviceController =
        deviceController ?? coordinator?.deviceController;
    final shellSessionController =
        sessionController ?? coordinator?.sessionController;
    final shellNetworkPolicy = networkPolicy ?? coordinator?.networkPolicy;
    final shellPreferences = preferences ?? coordinator?.preferences;
    final shellSegmentUploadedStream =
        segmentUploadedStream ?? coordinator?.bleService.segmentUploadedStream;
    final onboardingFactory = onboardingControllerFactory ??
        (coordinator == null
            ? null
            : () => _createDefaultOnboardingController(coordinator));
    if (onboardingFactory == null) {
      throw StateError(
        'An onboardingControllerFactory is required with an injected AppController.',
      );
    }
    return ValueListenableBuilder<AppViewState>(
      valueListenable: controller,
      builder: (context, state, child) {
        return MaterialApp(
          title: 'Echo',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: controller.themeMode,
          home: AppRouter(
            appController: controller,
            deviceController: shellDeviceController,
            sessionController: shellSessionController,
            networkPolicy: shellNetworkPolicy,
            preferences: shellPreferences,
            segmentUploadedStream: shellSegmentUploadedStream,
            onboardingControllerFactory: onboardingFactory,
          ),
          builder: (context, child) {
            final brightness = Theme.of(context).brightness;
            final iconBrightness = brightness == Brightness.dark
                ? Brightness.light
                : Brightness.dark;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: iconBrightness,
                statusBarBrightness: brightness,
                systemNavigationBarColor: EchoPalette.of(context).background,
                systemNavigationBarIconBrightness: iconBrightness,
              ),
              child: child!,
            );
          },
        );
      },
    );
  }
}

class AppRouter extends StatefulWidget {
  const AppRouter({
    required this.appController,
    required this.onboardingControllerFactory,
    this.deviceController,
    this.sessionController,
    this.networkPolicy,
    this.preferences,
    this.segmentUploadedStream,
    super.key,
  });

  final AppController appController;
  final DeviceController? deviceController;
  final SessionController? sessionController;
  final NetworkPolicy? networkPolicy;
  final SharedPreferences? preferences;
  final Stream<Object?>? segmentUploadedStream;
  final OnboardingController Function() onboardingControllerFactory;

  @override
  State<AppRouter> createState() => _AppRouterState();
}

class _AppRouterState extends State<AppRouter> {
  bool _loading = true;
  bool _onboardingComplete = false;
  late OnboardingController _onboardingController;
  int _onboardingGeneration = 0;

  /// Setup's spoken language: its own connection, made when setup first shows it.
  ApiService? _languageApi;
  SpokenLanguageStore? get _spokenLanguage => switch (widget.preferences) {
        final preferences? =>
          SpokenLanguageStore(api: _languageApi ??= ApiService(), preferences: preferences),
        null => null,
      };

  @override
  void initState() {
    super.initState();
    _onboardingController = widget.onboardingControllerFactory();
    _initializeOnboarding(_onboardingController, _onboardingGeneration);
    _signedOut = widget.appController.value.session.loggedOut;
    widget.appController.addListener(_onAppState);
  }

  bool _signedOut = false;

  /// Signed out (here, or revoked from another phone): setup starts over and every
  /// page left open on top closes, Settings included. Signing in again changes
  /// nothing here: the first run hands over to the app it already built.
  void _onAppState() {
    final signedOut = widget.appController.value.session.loggedOut;
    if (signedOut && !_signedOut && mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      unawaited(_restartOnboarding(resumePairingIfConfigured: false));
    }
    _signedOut = signedOut;
  }

  Future<void> _initializeOnboarding(
    OnboardingController controller,
    int generation, {
    bool resumePairingIfConfigured = false,
  }) async {
    await controller.initialize(
      resumePairingIfConfigured: resumePairingIfConfigured,
    );
    if (!mounted || generation != _onboardingGeneration) return;
    setState(() {
      _onboardingComplete = controller.value.completed;
      _loading = false;
    });
  }

  Future<void> _restartOnboarding({bool resumePairingIfConfigured = true}) async {
    final generation = ++_onboardingGeneration;
    final previous = _onboardingController;
    final replacement = widget.onboardingControllerFactory();
    _onboardingController = replacement;
    previous.dispose();
    if (mounted) {
      setState(() {
        _loading = true;
        _onboardingComplete = false;
      });
    }
    await _initializeOnboarding(
      replacement,
      generation,
      resumePairingIfConfigured: resumePairingIfConfigured,
    );
  }

  @override
  void dispose() {
    widget.appController.removeListener(_onAppState);
    _onboardingController.dispose();
    _languageApi?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        body: Center(
          child: Semantics(
            label: 'Loading setup progress',
            liveRegion: true,
            child: const CircularProgressIndicator(),
          ),
        ),
      );
    }
    final session = widget.appController.value.session;
    if (session.cleanupFailed && session.reason != null) {
      // Signed out from elsewhere, but the phone could not be cleared: say so
      return _SignedOutRetry(
        reason: session.reason!,
        error: session.error,
        onRetry: widget.sessionController?.signOutRevoked,
      );
    }
    if (!_onboardingComplete) {
      return OnboardingScreen(
        controller: _onboardingController,
        notice: widget.appController.value.session.reason,
        spokenLanguage: _spokenLanguage,
        firstResultWatcher: () {
          final api = ApiService();
          return FirstResultWatcher(working: api, updates: api, onDispose: api.dispose);
        },
        onComplete: () {
          // Signed in again after a logout: the next one counts
          widget.sessionController?.markSignedIn();
          setState(() => _onboardingComplete = true);
        },
      );
    }
    return MainShell(
      appController: widget.appController,
      deviceController: widget.deviceController,
      sessionController: widget.sessionController,
      networkPolicy: widget.networkPolicy,
      preferences: widget.preferences,
      segmentUploadedStream: widget.segmentUploadedStream,
      onRequireOnboarding: _restartOnboarding,
    );
  }
}

/// The phone was signed out from another, but clearing it failed: why, and a retry.
final class _SignedOutRetry extends StatelessWidget {
  const _SignedOutRetry({required this.reason, this.error, this.onRetry});

  final String reason;
  final String? error;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = EchoPalette.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(reason, style: textTheme.headlineLarge),
              const SizedBox(height: 12),
              Text(
                'Echo could not finish clearing this phone. Try again; if it keeps '
                'failing, delete and reinstall the app.',
                style: textTheme.bodyMedium?.copyWith(color: palette.text2),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(error!, style: textTheme.bodySmall),
              ],
              const SizedBox(height: 24),
              FilledButton(
                key: const Key('signed-out-retry'),
                onPressed: onRetry == null ? null : () => unawaited(onRetry!()),
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

OnboardingController _createDefaultOnboardingController(
  AppLifecycleCoordinator coordinator,
) {
  final api = ApiService(
    credentialStore: SharedPreferencesApiCredentialStore(
      preferences: () async => coordinator.preferences,
    ),
  );
  final permissions = DefaultOnboardingPermissions(
    notificationService: coordinator.notificationService,
    requestBluetoothAccess: () async {
      return coordinator.bleService.adapterState == DeviceAdapterState.on;
    },
  );
  final pairing = DeviceControllerOnboardingPairing(
    deviceController: coordinator.deviceController,
    hasIdentity: () async {
      final remoteId = coordinator.preferences.getString(
        DeviceIdentityStore.remoteIdKey,
      );
      return remoteId != null && remoteId.isNotEmpty;
    },
  );
  return OnboardingController(
    devAccount: BuildDefaults.devAccount(),
    api: ApiServiceOnboardingApi(api),
    permissions: permissions,
    pairing: pairing,
    preferences: SharedPreferencesAppPreferences(coordinator.preferences),
    onDispose: () {
      permissions.dispose();
      api.dispose();
    },
  );
}

class MainShell extends StatefulWidget {
  const MainShell({
    required this.appController,
    this.deviceController,
    this.sessionController,
    this.networkPolicy,
    this.preferences,
    this.segmentUploadedStream,
    this.onSettingsTap,
    this.onRequireOnboarding,
    this.apiServiceFactory,
    super.key,
  });

  final AppController appController;
  final DeviceController? deviceController;
  final SessionController? sessionController;
  final NetworkPolicy? networkPolicy;
  final SharedPreferences? preferences;
  final Stream<Object?>? segmentUploadedStream;
  final VoidCallback? onSettingsTap;
  final VoidCallback? onRequireOnboarding;

  /// The server connection the account is read through (the circle's initial); the
  /// app's own unless injected.
  final ApiService Function()? apiServiceFactory;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  /// One navigator per tab; Library's takes the pages the requests open.
  final tabNavigators = List.generate(3, (_) => GlobalKey<NavigatorState>());

  /// One server connection and one memory for Today and the Library.
  final ApiService _api = ApiService();
  late final MemoriesController _memories = MemoriesController(api: _api);

  @override
  void initState() {
    super.initState();
    TabNavigators.keys = tabNavigators;
    widget.appController.pendingChatSessionId.addListener(_showAskFirstPage);
    widget.appController.pendingChatQuestion.addListener(_showAskFirstPage);
    widget.appController.pendingAssistant.addListener(_showAskFirstPage);
    widget.appController.topRequests.addListener(_showTabTop);
  }


  /// A session or a question asked for lands on Ask's first page, never under History
  /// or a saved item left open there.
  void _showAskFirstPage() {
    final controller = widget.appController;
    if (controller.pendingChatSessionId.value == null &&
        controller.pendingChatQuestion.value == null &&
        controller.pendingAssistant.value == null) {
      return;
    }
    tabNavigators[AppController.askTab].currentState?.popUntil((route) => route.isFirst);
  }

  /// A notification or dictation lands on its tab's first page, with no sheet over it.
  void _showTabTop() {
    Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
    tabNavigators[widget.appController.topTab].currentState?.popUntil((route) => route.isFirst);
  }

  @override
  void dispose() {
    widget.appController.pendingChatSessionId.removeListener(_showAskFirstPage);
    widget.appController.pendingChatQuestion.removeListener(_showAskFirstPage);
    widget.appController.pendingAssistant.removeListener(_showAskFirstPage);
    widget.appController.topRequests.removeListener(_showTabTop);
    if (identical(TabNavigators.keys, tabNavigators)) TabNavigators.keys = const [];
    _memories.dispose();
    _api.dispose();
    super.dispose();
  }

  /// The user's circle: opens the account sheet.
  Widget _account() => Builder(
        builder: (context) => AccountButton(
          onTap: () => showAccountSheet(
            context,
            appController: widget.appController,
            deviceController: widget.deviceController,
            sessionController: widget.sessionController,
            networkPolicy: widget.networkPolicy,
            preferences: widget.preferences,
            onRequireOnboarding: widget.onRequireOnboarding,
            apiServiceFactory: widget.apiServiceFactory,
            onOpenTranscripts: () {
              unawaited(widget.appController.setSelectedTab(AppController.todayTab));
            },
          ),
        ),
      );

  /// The device pill (Today, Ask) and the firmware tip: the Echo screen.
  void _openDevice(BuildContext context) {
    if (widget.onSettingsTap != null) {
      widget.onSettingsTap!();
      return;
    }
    unawaited(openEchoDevice(
      context,
      appController: widget.appController,
      deviceController: widget.deviceController,
      preferences: widget.preferences,
      onRequireOnboarding: widget.onRequireOnboarding,
    ));
  }

  /// The Tasks page, on [navigator]'s stack.
  void _pushTasks(NavigatorState navigator) {
    navigator.push(
      MaterialPageRoute(
        builder: (_) => TasksPage(
          segmentUploadedStream: widget.segmentUploadedStream,
          onAsk: widget.appController.requestAsk,
        ),
      ),
    );
  }

  /// A tasks request (a notification): Library opens, with the Tasks page on it.
  void _openTasksInLibrary() {
    unawaited(widget.appController.setSelectedTab(AppController.libraryTab));
    final navigator = tabNavigators[AppController.libraryTab].currentState;
    if (navigator != null) {
      navigator.popUntil((route) => route.isFirst);
      _pushTasks(navigator);
    }
  }

  /// The pill's long press: mute, or resume listening.
  Future<void> _toggleMute(BuildContext context, DeviceStatus status) async {
    final controller = widget.deviceController;
    if (controller == null) return;
    final mute = status.connectionState == DeviceConnectionState.listening;
    final messenger = ScaffoldMessenger.of(context);
    unawaited(HapticFeedback.mediumImpact());
    void say(String message) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
    try {
      await controller.setMuted(mute);
      say(mute ? 'Echo is muted. Hold the pill again to listen.' : 'Echo is listening again.');
    } catch (_) {
      say('Echo could not update the microphone.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return PersonRequestListener(
      request: widget.appController.pendingPersonId,
      onAsk: widget.appController.requestAsk,
      navigator: tabNavigators[AppController.libraryTab],
      onShow: () => unawaited(widget.appController.setSelectedTab(AppController.libraryTab)),
      child: TasksRequestListener(
        requests: widget.appController.openTasksRequests,
        onOpen: _openTasksInLibrary,
        child: ValueListenableBuilder<AppViewState>(
          valueListenable: widget.appController,
          builder: (context, state, child) {
            final pill = DevicePill(
              status: state.device,
              onTap: () => _openDevice(context),
              onLongPress: widget.deviceController == null
                  ? null
                  : () => unawaited(_toggleMute(context, state.device)),
            );
            return Scaffold(
              body: EchoAppShell(
                  selectedIndex: state.selectedTab,
                  onDestinationSelected: (index) {
                    unawaited(widget.appController.setSelectedTab(index));
                  },
                  navigatorKeys: tabNavigators,
                  children: [
                    HomeScreen(
                      api: _api,
                      memories: _memories,
                      deviceStatus: state.device,
                      headerAction: pill,
                      accountAction: _account(),
                      onReconnect: widget.deviceController?.reconnect,
                      onPair: widget.onRequireOnboarding,
                      onAsk: widget.appController.requestAsk,
                      onOpenChat: (sessionId) => sessionId == null
                          ? widget.appController.handleNotificationPayload(
                              NotificationService.voicePayloadPrefix)
                          : widget.appController.requestOpenSession(sessionId),
                      onOpenTasks: () => _pushTasks(tabNavigators[AppController.todayTab].currentState!),
                      segmentUploadedStream: widget.segmentUploadedStream,
                      firmwareUpdate: AppRuntime.maybeCoordinator?.firmwareUpdate,
                      onOpenDevice: () => _openDevice(context),
                      routineRunsChanged: widget.appController.routineRunsChanged,
                      onOpenThread: widget.appController.requestOpenThread,
                      onOpenAssistant: widget.appController.requestOpenAssistant,
                      onAppsChanged: widget.appController.assistantsEdited,
                      onOpenAppResults: widget.appController.requestOpenRoutines,
                    ),
                    ChatScreen(
                      headerAction: pill,
                      accountAction: _account(),
                      dictation: widget.appController.askDictation,
                      onDictate: widget.appController.setAskDictation,
                      openSessionRequest: widget.appController.pendingChatSessionId,
                      composerFocusRequest: widget.appController.composerFocusRequest,
                      threadUpdates: widget.appController.threadUpdates,
                      assistantsChanged: widget.appController.assistantsChanged,
                      askView: widget.appController.askView,
                      routinesFilter: widget.appController.routinesFilter,
                      routineRunsChanged: widget.appController.routineRunsChanged,
                      segmentUploadedStream: widget.segmentUploadedStream,
                      appState: widget.appController,
                      askRequest: widget.appController.pendingChatQuestion,
                      assistantRequest: widget.appController.pendingAssistant,
                      photoTaker: AppRuntime.maybeCoordinator?.photoService,
                    ),
                    LibraryScreen(
                      active: state.selectedTab == AppController.libraryTab,
                      accountAction: _account(),
                      memories: _memories,
                      api: _api,
                      places: AppRuntime.maybeCoordinator?.placesVisited,
                      placesOn: AppRuntime.maybeCoordinator?.placesVisited.on,
                      onAsk: widget.appController.requestAsk,
                      segmentUploadedStream: widget.segmentUploadedStream,
                      onOpenAssistant: widget.appController.requestOpenAssistant,
                      onAppsChanged: widget.appController.assistantsEdited,
                      onOpenResults: (id) =>
                          widget.appController.requestOpenRoutines(routineId: id),
                      onOpenThread: widget.appController.requestOpenThread,
                      loadCounts: () => loadLibraryCounts(
                        memory: _api,
                        saved: _api,
                        apps: _api,
                        places: _api,
                        placesOn: AppRuntime.maybeCoordinator?.placesVisited.on.value ?? false,
                      ),
                    ),
                  ],
                ),
            );
          },
        ),
      ),
    );
  }
}
