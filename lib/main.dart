import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter/services.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

final ValueNotifier<ThemeMode> appThemeMode = ValueNotifier(ThemeMode.light);

class NotificationService {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static const _settingsChannel = MethodChannel('dose_certa/settings');
  static bool _initialized = false;
  static Future<void>? _initialization;
  static List<Medicine>? _pendingMedicines;

  static Future<void> start() => _initialization ??= initialize();

  static Future<void> waitUntilReady() async {
    return;
  }

  static Future<bool> requestPermissions() async {
    final notificationsEnabled = await requestNotificationPermission();
    final alarmsEnabled = await requestAlarmPermission();
    return notificationsEnabled && alarmsEnabled;
  }

  static Future<bool> requestNotificationPermission() async {
    if (!_initialized) return false;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      try {
        await android.requestNotificationsPermission();
      } catch (_) {}
      return await android.areNotificationsEnabled() ?? false;
    }
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    return await ios?.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        ) ??
        true;
  }

  static Future<bool> requestAlarmPermission() async {
    if (!_initialized) return false;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return true;
    try {
      await android.requestExactAlarmsPermission();
    } catch (_) {}
    return await android.canScheduleExactNotifications() ?? false;
  }

  static Future<bool> notificationsEnabled() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) return await android.areNotificationsEnabled() ?? false;
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    if (ios == null) return true;
    final permissions = await ios.checkPermissions();
    return permissions?.isEnabled ?? false;
  }

  static Future<bool> alarmsEnabled() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return true;
    return await android.canScheduleExactNotifications() ?? false;
  }

  static Future<void> openNotificationSettings() async {
    try {
      await _settingsChannel.invokeMethod<void>('openNotificationSettings');
    } catch (_) {}
  }

  static Future<void> openAlarmSettings() async {
    try {
      await _settingsChannel.invokeMethod<void>('openAlarmSettings');
    } catch (_) {}
  }

  static Future<void> initialize() async {
    try {
      tz.initializeTimeZones();
      final timezone = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(timezone.identifier));
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('ic_notification'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      );
      await _plugin.initialize(settings: settings);
      _initialized = true;
      final pendingMedicines = _pendingMedicines;
      _pendingMedicines = null;
      if (pendingMedicines != null) await schedule(pendingMedicines);
    } catch (error, stackTrace) {
      debugPrint('Falha ao inicializar notificações: $error\n$stackTrace');
      _initialized = false;
    }
  }

  static Future<void> schedule(
    List<Medicine> medicines, {
    bool allowExactAlarms = true,
  }) async {
    if (!_initialized) {
      _pendingMedicines = List<Medicine>.from(medicines);
      return;
    }
    await _plugin.cancelAll();
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final exactAllowed = allowExactAlarms &&
        (await android?.canScheduleExactNotifications() ?? false);
    for (final medicine in medicines) {
      for (var index = 0; index < medicine.schedule.length; index++) {
        final time = _parseTime(medicine.schedule[index]);
        final now = tz.TZDateTime.now(tz.local);
        var date = tz.TZDateTime(
          tz.local,
          now.year,
          now.month,
          now.day,
          time.$1,
          time.$2,
        );
        if (date.isBefore(now)) date = date.add(const Duration(days: 1));
        final id = (medicine.name.hashCode.abs() % 100000) * 100 + index;
        try {
          await _plugin.zonedSchedule(
            id: id,
            title: 'Hora do remédio',
            body: 'Está na hora de tomar ${medicine.name}.',
            scheduledDate: date,
            notificationDetails: const NotificationDetails(
              android: AndroidNotificationDetails(
                'dose_certa_remedios_v7',
                'Alarmes dos remédios',
                channelDescription: 'Lembretes para tomar os remédios',
                importance: Importance.max,
                priority: Priority.high,
                playSound: true,
                enableVibration: true,
                category: AndroidNotificationCategory.alarm,
                audioAttributesUsage: AudioAttributesUsage.alarm,
                icon: 'ic_notification',
              ),
              iOS: DarwinNotificationDetails(
                presentAlert: true,
                presentSound: true,
              ),
            ),
            androidScheduleMode: exactAllowed
                ? AndroidScheduleMode.exactAllowWhileIdle
                : AndroidScheduleMode.inexactAllowWhileIdle,
            matchDateTimeComponents: DateTimeComponents.time,
          );
        } catch (error, stackTrace) {
          debugPrint('Falha ao agendar ${medicine.name} às ${medicine.schedule[index]}: $error\n$stackTrace');
        }
      }
    }
  }

  static (int, int) _parseTime(String value) {
    final normalized = value.trim().toUpperCase();
    final isPm = normalized.contains('PM');
    final isAm = normalized.contains('AM');
    final parts = normalized.replaceAll(RegExp(r'[^0-9:]'), '').split(':');
    var hour = int.tryParse(parts.first) ?? 8;
    final minute = int.tryParse(parts.last) ?? 0;
    if (isPm && hour < 12) hour += 12;
    if (isAm && hour == 12) hour = 0;
    return (hour, minute);
  }

  static Future<void> cancelAll() async {
    _pendingMedicines = null;
    if (_initialized) await _plugin.cancelAll();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppCredits.verify();
  await Hive.initFlutter();
  await AppDatabase.open();
  await NotificationService.start();
  appThemeMode.value =
      AppDatabase.account.get('dark_mode', defaultValue: false) as bool
      ? ThemeMode.dark
      : ThemeMode.light;
  runApp(const DoseCertaApp());
}

class AppDatabase {
  static late Box<dynamic> account;
  static late Box<dynamic> medicines;
  static late Box<dynamic> doses;
  static late Box<dynamic> shopping;

  static Future<void> open() async {
    account = await Hive.openBox('account');
    medicines = await Hive.openBox('medicines');
    doses = await Hive.openBox('dose_records');
    shopping = await Hive.openBox('shopping_list');
    if (account.get('schema') != 1) {
      await account.clear();
      await medicines.clear();
      await doses.clear();
      await shopping.clear();
      await account.put('schema', 1);
    }
    final users = account.get('users');
    if (users == null) {
      final username = account.get('username');
      if (username != null) {
        await account.put('usernames', [username]);
        await account.putAll({
          'user:$username:name': account.get('name', defaultValue: username),
          'user:$username:password': account.get('password', defaultValue: ''),
          'user:$username:dark_mode': account.get(
            'dark_mode',
            defaultValue: false,
          ),
          'user:$username:reminders': account.get(
            'reminders',
            defaultValue: true,
          ),
        });
        if (account.get('logged_in', defaultValue: false) as bool) {
          await account.put('active_user', username);
        }
      } else {
        await account.put('usernames', <String>[]);
      }
    }
  }

  static String? get activeUsername => account.get('active_user') as String?;

  static Map<String, dynamic> get users {
    final usernames = List<String>.from(
      account.get('usernames', defaultValue: <String>[]) as List,
    );
    return {
      for (final username in usernames)
        username: {
          'username': username,
          'name': account.get('user:$username:name', defaultValue: username),
          'password': account.get('user:$username:password', defaultValue: ''),
          'dark_mode': account.get(
            'user:$username:dark_mode',
            defaultValue: false,
          ),
          'reminders': account.get(
            'user:$username:reminders',
            defaultValue: true,
          ),
        },
    };
  }

  static Future<void> setActiveUser(Map<String, dynamic> user) async {
    final username = user['username'] as String;
    await account.putAll({
      'active_user': username,
      'username': username,
      'name': user['name'],
      'password': user['password'],
      'dark_mode': user['dark_mode'] ?? false,
      'reminders': user['reminders'] ?? true,
      'logged_in': true,
    });
    await account.putAll({
      'user:$username:name': user['name'],
      'user:$username:password': user['password'],
      'user:$username:dark_mode': user['dark_mode'] ?? false,
      'user:$username:reminders': user['reminders'] ?? true,
    });
  }
}

/// Créditos oficiais do Dose Certa.
///
/// Centralizar estes dados evita que sejam alterados em uma tela e esquecidos
/// em outra. A verificação é executada ao iniciar o aplicativo.
abstract final class AppCredits {
  static const developers = ['Danilo', 'Pietro', 'Erik', 'Eduarda'];
  static const footer = 'Devs: Danilo • Pietro • Erik • Eduarda';

  static void verify() {
    const officialNames = ['Danilo', 'Pietro', 'Erik', 'Eduarda'];
    if (developers.length != officialNames.length ||
        !developers.asMap().entries.every(
          (entry) => entry.value == officialNames[entry.key],
        ) ||
        footer != 'Devs: Danilo • Pietro • Erik • Eduarda') {
      throw StateError('Os créditos oficiais do Dose Certa foram alterados.');
    }
  }
}

class DoseCertaApp extends StatelessWidget {
  const DoseCertaApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: appThemeMode,
    builder: (context, themeMode, _) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Dose Certa',
      locale: const Locale('pt', 'BR'),
      supportedLocales: const [Locale('pt', 'BR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF5548C8),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF8F9FE),
        fontFamily: 'Arial',
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFFF8F9FE),
          foregroundColor: Color(0xFF24233B),
          elevation: 0,
          surfaceTintColor: Colors.transparent,
        ),
        navigationBarTheme: const NavigationBarThemeData(
          backgroundColor: Colors.white,
          indicatorColor: Color(0xFFE5E1FF),
          labelTextStyle: WidgetStatePropertyAll(
            TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
          ),
          height: 74,
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 1,
          shadowColor: Color(0x1A3440A0),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(20)),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF5548C8),
            foregroundColor: Colors.white,
            elevation: 0,
            minimumSize: const Size.fromHeight(54),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: Color(0xFFF6F5FC),
          contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 18),
          floatingLabelStyle: TextStyle(
            color: Color(0xFF6256D9),
            fontWeight: FontWeight.w700,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(16)),
            borderSide: BorderSide(color: Color(0xFFE0DDF1)),
          ),
        ),
      ),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF8C82FF),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
        fontFamily: 'Arial',
        scaffoldBackgroundColor: const Color(0xFF101322),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF101322),
          foregroundColor: Color(0xFFF0EEFF),
          elevation: 0,
          surfaceTintColor: Colors.transparent,
        ),
        cardTheme: const CardThemeData(
          color: Color(0xFF1B2033),
          elevation: 1,
          shadowColor: Color(0x55000000),
          surfaceTintColor: Colors.transparent,
        ),
        navigationBarTheme: const NavigationBarThemeData(
          backgroundColor: Color(0xFF171B2C),
          indicatorColor: Color(0xFF403A78),
          height: 74,
          labelTextStyle: WidgetStatePropertyAll(
            TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
          ),
        ),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: Color(0xFF20263B),
          contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 18),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(16)),
            borderSide: BorderSide(color: Color(0xFF4B5272)),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: Color(0xFF7569E8),
            foregroundColor: Colors.white,
            minimumSize: Size.fromHeight(54),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(16)),
            ),
          ),
        ),
      ),
      themeMode: themeMode,
      home: const AuthGate(),
    ),
  );
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final Future<bool> _session = _hasSession();

  Future<bool> _hasSession() async {
    return AppDatabase.account.get('logged_in', defaultValue: false) as bool;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _session,
    builder: (context, snapshot) {
      if (!snapshot.hasData)
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      return snapshot.data! ? const HomePage() : const LoginPage();
    },
  );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _obscurePassword = true;
  bool _creatingAccount = false;
  String? _error;

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final username = _username.text.trim().toLowerCase();
    final users = AppDatabase.users;
    if (_creatingAccount) {
      if (users.containsKey(username)) {
        setState(() => _error = 'Este usuário já existe neste aparelho.');
        return;
      }
      final user = <String, dynamic>{
        'username': username,
        'password': _password.text,
        'name': _username.text.trim(),
        'dark_mode': false,
        'reminders': true,
      };
      final usernames = List<String>.from(
        AppDatabase.account.get('usernames', defaultValue: <String>[]) as List,
      )..add(username);
      AppDatabase.account.put('usernames', usernames);
      AppDatabase.setActiveUser(user);
    } else if (!users.containsKey(username) ||
        _password.text != (users[username] as Map)['password']) {
      setState(() => _error = 'Usuário ou senha incorretos.');
      return;
    } else {
      await AppDatabase.setActiveUser(
        Map<String, dynamic>.from(users[username] as Map),
      );
    }
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute(builder: (_) => const HomePage()));
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: _creatingAccount
              ? const [Color(0xFFFFEEE9), Color(0xFFFFF9F7), Color(0xFFF0E9FF)]
              : const [Color(0xFFEDEBFF), Color(0xFFF9F8FF), Color(0xFFE8F2FF)],
        ),
      ),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 470),
              padding: const EdgeInsets.fromLTRB(23, 29, 23, 20),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(.94),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: Colors.white, width: 1.5),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x24174C45),
                    blurRadius: 34,
                    offset: Offset(0, 16),
                  ),
                ],
              ),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: _creatingAccount
                              ? const Color(0xFFFFE4DB)
                              : const Color(0xFFE5E2FF),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          _creatingAccount
                              ? 'NOVA JORNADA'
                              : 'BEM-VINDA DE VOLTA',
                          style: TextStyle(
                            color: _creatingAccount
                                ? const Color(0xFFBC5846)
                                : const Color(0xFF5549B8),
                            fontWeight: FontWeight.w800,
                            letterSpacing: .7,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Container(
                      width: 76,
                      height: 76,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: _creatingAccount
                              ? const [Color(0xFFFF9478), Color(0xFFE75C77)]
                              : const [Color(0xFF7468EC), Color(0xFF5145B9)],
                        ),
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          BoxShadow(
                            color:
                                (_creatingAccount
                                        ? const Color(0xFFE75C77)
                                        : const Color(0xFF6256D9))
                                    .withOpacity(.28),
                            blurRadius: 18,
                            offset: const Offset(0, 9),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.medication_rounded,
                        color: Colors.white,
                        size: 40,
                      ),
                    ),
                    const SizedBox(height: 25),
                    Text(
                      _creatingAccount
                          ? 'Vamos começar?'
                          : 'Bem-vinda ao Dose Certa',
                      style: const TextStyle(
                        fontSize: 29,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF173B3A),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _creatingAccount
                          ? 'Seu espaço de cuidado começa aqui. Leva menos de um minuto.'
                          : 'Continue de onde parou e cuide da sua rotina com leveza.',
                      style: const TextStyle(
                        fontSize: 16,
                        height: 1.35,
                        color: Color(0xFF65627A),
                      ),
                    ),
                    const SizedBox(height: 30),
                    TextFormField(
                      controller: _username,
                      decoration: InputDecoration(
                        labelText: _creatingAccount
                            ? 'Como devemos te chamar?'
                            : 'Usuário',
                        prefixIcon: const Icon(Icons.person_outline),
                      ),
                      validator: (value) =>
                          value == null || value.trim().length < 3
                          ? 'Use pelo menos 3 caracteres'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _password,
                      obscureText: _obscurePassword,
                      decoration: InputDecoration(
                        labelText: _creatingAccount
                            ? 'Crie uma senha segura'
                            : 'Senha',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                      validator: (value) => value == null || value.length < 6
                          ? 'A senha deve ter pelo menos 6 caracteres'
                          : null,
                    ),
                    if (_creatingAccount) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _confirmPassword,
                        obscureText: _obscurePassword,
                        decoration: const InputDecoration(
                          labelText: 'Confirme sua senha',
                          prefixIcon: Icon(Icons.verified_user_outlined),
                        ),
                        validator: (value) => value != _password.text
                            ? 'As senhas precisam ser iguais'
                            : null,
                      ),
                    ],
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          _error!,
                          style: const TextStyle(color: Colors.red),
                        ),
                      ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: _creatingAccount
                            ? const Color(0xFFE75C77)
                            : const Color(0xFF6256D9),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        minimumSize: const Size.fromHeight(56),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Text(
                        _creatingAccount ? 'Criar minha conta' : 'Entrar',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    TextButton(
                      onPressed: () => setState(() {
                        _creatingAccount = !_creatingAccount;
                        _error = null;
                      }),
                      child: Text(
                        _creatingAccount
                            ? 'Já tenho uma conta'
                            : 'Ainda não tenho uma conta',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class Dose {
  Dose(this.time, this.id, {this.taken = false});
  final String time;
  final String id;
  bool taken;
}

class Medicine {
  Medicine(
    this.name,
    this.detail,
    this.unitsPerPackage,
    this.packages,
    this.remainingUnits,
    this.packageType,
    this.schedule,
    this.dailyUnits,
    this.endDate,
    this.color,
  );
  final String name;
  final String detail;
  final int unitsPerPackage;
  int packages;
  int remainingUnits;
  final String packageType;
  final List<String> schedule;
  final int dailyUnits;
  final DateTime endDate;
  final Color color;

  int get stock => remainingUnits;

  int get stockDays =>
      dailyUnits == 0 ? 0 : (remainingUnits + dailyUnits - 1) ~/ dailyUnits;
  DateTime get treatmentEnd => endDate;
  DateTime get stockEnd => DateTime.now().add(Duration(days: stockDays - 1));
  bool get endsEarly => stockEnd.isBefore(endDate);

  bool takeUnit() {
    if (remainingUnits > 1) {
      remainingUnits--;
      return true;
    }
    if (remainingUnits == 1 && packages > 1) {
      packages--;
      remainingUnits = unitsPerPackage;
      return true;
    }
    if (remainingUnits == 1) {
      remainingUnits = 0;
      packages = 0;
      return true;
    }
    return false;
  }

  void restoreUnit() {
    if (packages == 0 && remainingUnits == 0) {
      packages = 1;
      remainingUnits = 1;
    } else if (remainingUnits < unitsPerPackage) {
      remainingUnits++;
    } else {
      packages++;
      remainingUnits = 1;
    }
  }
}

class ShoppingItem {
  ShoppingItem(this.name, this.detail, {this.completed = false});
  final String name;
  final String detail;
  bool completed;
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  int _page = 0;
  late final Future<void> _load = _loadMedicines();
  Timer? _clockTimer;
  String _username =
      AppDatabase.account.get('name', defaultValue: 'Usuário') as String;
  bool _reminders = true;
  bool _notificationsAllowed = false;
  bool _alarmsAllowed = false;
  bool _waitingForNotificationPermission = false;
  bool _waitingForAlarmPermission = false;
  final _medicines = <Medicine>[];
  final _doses = <Dose>[];
  final _shopping = <ShoppingItem>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _clockTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissionState();
    }
  }

  int get _taken => _doses.where((dose) => dose.taken).length;
  String _date(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';

  String get _todayLabel {
    final today = DateTime.now();
    return '${today.day.toString().padLeft(2, '0')}/${today.month.toString().padLeft(2, '0')}';
  }

  String _todayKey() {
    final today = DateTime.now();
    return '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
  }

  String _doseKey(String medicine, String time) =>
      '${AppDatabase.activeUsername}|${_todayKey()}|$medicine|$time';

  String _medicineKey(String name) => '${AppDatabase.activeUsername}|$name';

  Future<void> _saveActiveUser(Map<String, dynamic> changes) async {
    final username = AppDatabase.activeUsername;
    if (username == null) return;
    final users = AppDatabase.users;
    final user = Map<String, dynamic>.from(users[username] as Map);
    user.addAll(changes);
    await AppDatabase.setActiveUser(user);
  }

  Future<void> _loadMedicines() async {
    await NotificationService.waitUntilReady();
    _username =
        AppDatabase.account.get('name', defaultValue: 'Usuário') as String;
    _reminders =
        AppDatabase.account.get('reminders', defaultValue: true) as bool;
    await _refreshPermissionState(updateNotifications: false);
    appThemeMode.value =
        AppDatabase.account.get('dark_mode', defaultValue: false) as bool
        ? ThemeMode.dark
        : ThemeMode.light;
    for (final entry in AppDatabase.medicines.toMap().entries) {
      if (!entry.key.toString().startsWith('${AppDatabase.activeUsername}|')) {
        continue;
      }
      final value = entry.value;
      final data = Map<String, dynamic>.from(value as Map);
      _medicines.add(
        Medicine(
          data['name'],
          data['detail'],
          data['units'],
          data['packages'],
          data['remaining'],
          data['packageType'],
          List<String>.from(data['schedule']),
          data['daily'],
          DateTime.parse(data['endDate']),
          const Color(0xFFDDEBFF),
        ),
      );
    }
    for (final entry in AppDatabase.shopping.toMap().entries) {
      if (!entry.key.toString().startsWith('${AppDatabase.activeUsername}|')) {
        continue;
      }
      final data = Map<String, dynamic>.from(entry.value as Map);
      _shopping.add(
        ShoppingItem(
          data['name'] as String,
          data['detail'] as String? ?? 'Reposição de estoque',
          completed: data['completed'] as bool? ?? false,
        ),
      );
    }
    for (final medicine in _medicines) {
      for (final time in medicine.schedule) {
        final id = _doseKey(medicine.name, time);
        _doses.add(
          Dose(
            time,
            id,
            taken: AppDatabase.doses.get(id, defaultValue: false) as bool,
          ),
        );
      }
    }
    await _updateNotifications();
    if (mounted) setState(() {});
  }

  Future<void> _updateNotifications() async {
    if (_reminders && _notificationsAllowed) {
      await NotificationService.schedule(
        _medicines,
        allowExactAlarms: _alarmsAllowed,
      );
    } else {
      await NotificationService.cancelAll();
    }
  }

  Future<void> _refreshPermissionState({bool updateNotifications = true}) async {
    final notificationsAllowed =
        await NotificationService.notificationsEnabled();
    final alarmsAllowed = await NotificationService.alarmsEnabled();
    if (!mounted) return;
    final shouldEnableNotifications =
        _waitingForNotificationPermission && notificationsAllowed;
    final shouldEnableAlarms = _waitingForAlarmPermission && alarmsAllowed;
    final shouldDisable = _reminders && !notificationsAllowed;
    setState(() {
      _notificationsAllowed = notificationsAllowed;
      _alarmsAllowed = alarmsAllowed;
      if (shouldEnableNotifications) _reminders = true;
      if (shouldDisable) _reminders = false;
    });
    _waitingForNotificationPermission = false;
    _waitingForAlarmPermission = false;
    if (shouldDisable) await _saveActiveUser({'reminders': false});
    if (shouldEnableNotifications) await _saveActiveUser({'reminders': true});
    if (shouldEnableAlarms || shouldEnableNotifications) {
      await _updateNotifications();
    }
    if (updateNotifications) await _updateNotifications();
  }

  Future<void> _saveMedicines() async {
    final keys = AppDatabase.medicines.keys
        .where(
          (key) => key.toString().startsWith('${AppDatabase.activeUsername}|'),
        )
        .toList();
    for (final key in keys) await AppDatabase.medicines.delete(key);
    for (final medicine in _medicines) {
      await AppDatabase.medicines.put(_medicineKey(medicine.name), {
        'name': medicine.name,
        'detail': medicine.detail,
        'units': medicine.unitsPerPackage,
        'packages': medicine.packages,
        'remaining': medicine.remainingUnits,
        'packageType': medicine.packageType,
        'schedule': medicine.schedule,
        'daily': medicine.dailyUnits,
        'endDate': medicine.endDate.toIso8601String(),
      });
    }
  }

  Medicine? _medicineForDose(Dose dose) {
    for (final item in _medicines) {
      if (dose.id.contains('|${item.name}|')) {
        return item;
      }
    }
    return null;
  }

  Future<void> _setDose(Dose dose, bool value) async {
    var stockEnded = false;
    final medicine = _medicineForDose(dose);
    if (medicine == null) {
      return;
    }
    setState(() {
      if (dose.taken == value) return;
      dose.taken = value;
      if (value && !medicine.takeUnit()) {
        dose.taken = false;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Estoque esgotado. Cadastre uma nova embalagem.'),
          ),
        );
      } else if (!value) {
        medicine.restoreUnit();
      } else if (medicine.stock == 0) {
        stockEnded = true;
      }
    });
    if (stockEnded) {
      await _addToShopping(
        medicine.name,
        medicine.detail.isEmpty ? 'Reposição de estoque' : medicine.detail,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${medicine.name} acabou e foi para a lista de compras.',
            ),
          ),
        );
      }
    }
    await _saveMedicines();
    await _saveTakenDoses();
  }

  Future<void> _saveTakenDoses() async {
    for (final dose in _doses) {
      await AppDatabase.doses.put(dose.id, dose.taken);
    }
  }


  String _shoppingKey(String name) => '${AppDatabase.activeUsername}|$name';

  Future<void> _saveShopping() async {
    final keys = AppDatabase.shopping.keys
        .where(
          (key) => key.toString().startsWith('${AppDatabase.activeUsername}|'),
        )
        .toList();
    for (final key in keys) await AppDatabase.shopping.delete(key);
    for (final item in _shopping) {
      await AppDatabase.shopping.put(_shoppingKey(item.name), {
        'name': item.name,
        'detail': item.detail,
        'completed': item.completed,
      });
    }
  }

  Future<void> _addToShopping(String name, String detail) async {
    if (_shopping.any(
      (item) => item.name.toLowerCase() == name.toLowerCase(),
    )) {
      return;
    }
    setState(() => _shopping.add(ShoppingItem(name, detail)));
    await _saveShopping();
  }

  Future<void> _addManualShoppingItem() async {
    final name = TextEditingController();
    final detail = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Adicionar à lista'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Nome do remédio'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: detail,
              decoration: const InputDecoration(
                labelText: 'Observação (opcional)',
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Fechar',
            onPressed: () => Navigator.pop(dialogContext),
            icon: const Icon(Icons.close_rounded),
          ),
          FilledButton(
            onPressed: () {
              if (name.text.trim().isNotEmpty) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: const Text('Adicionar'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await _addToShopping(
        name.text.trim(),
        detail.text.trim().isEmpty
            ? 'Adicionado manualmente'
            : detail.text.trim(),
      );
    }
    name.dispose();
    detail.dispose();
  }

  Future<void> _addMedicine() async {
    await _openMedicineForm();
  }

  Future<void> _openMedicineForm({Medicine? editing}) async {
    final name = TextEditingController();
    final detail = TextEditingController();
    final packages = TextEditingController();
    final units = TextEditingController();
    final daily = TextEditingController();
    if (editing != null) {
      name.text = editing.name;
      detail.text = editing.detail;
      packages.text = '${editing.packages}';
      units.text = '${editing.unitsPerPackage}';
      daily.text = '${editing.dailyUnits}';
    }
    final saved = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _MedicineSheet(
        name: name,
        detail: detail,
        packages: packages,
        units: units,
        daily: daily,
        endDate: editing?.endDate,
        times: editing == null
            ? const []
            : editing.schedule.map(_parseTime).toList(),
        initialPackage: editing?.packageType,
        title: editing == null ? 'Novo remédio' : 'Editar remédio',
      ),
    );
    if (saved != null && name.text.trim().isNotEmpty) {
      final packageCount = int.tryParse(packages.text) ?? 0;
      final unitsPerPackage = int.tryParse(units.text) ?? 0;
      final dailyUnits = int.tryParse(daily.text) ?? 0;
      if (packageCount <= 0 || unitsPerPackage <= 0 || dailyUnits <= 0) return;
      final schedule = List<String>.from(saved['schedule'] as List);
      final endDate = DateTime.parse(saved['end_date']!);
      final medicine = Medicine(
        name.text.trim(),
        detail.text.trim().isEmpty
            ? 'Uso conforme receita'
            : detail.text.trim(),
        unitsPerPackage,
        packageCount,
        editing?.remainingUnits ?? packageCount * unitsPerPackage,
        saved['package']!,
        schedule,
        dailyUnits,
        endDate,
        const Color(0xFFDDEBFF),
      );
      setState(() {
        if (editing == null) {
          _medicines.add(medicine);
          _doses.addAll(
            schedule.map((time) => Dose(time, _doseKey(medicine.name, time))),
          );
        } else {
          final index = _medicines.indexOf(editing);
          final oldDoseIds = _doses
              .where((dose) => dose.id.contains('|${editing.name}|'))
              .toList();
          _medicines[index] = medicine;
          _doses.removeWhere((dose) => dose.id.contains('|${editing.name}|'));
          _doses.addAll(
            schedule.map(
              (time) => Dose(
                time,
                _doseKey(medicine.name, time),
                taken: oldDoseIds.any(
                  (dose) => dose.time == time && dose.taken,
                ),
              ),
            ),
          );
        }
      });
      await _saveMedicines();
      await _saveTakenDoses();
      await _updateNotifications();
    }
  }

  TimeOfDay _parseTime(String value) {
    final parts = value.split(':');
    return TimeOfDay(
      hour: int.tryParse(parts.first) ?? 8,
      minute: int.tryParse(parts.last) ?? 0,
    );
  }

  Future<void> _editMedicine(Medicine medicine) =>
      _openMedicineForm(editing: medicine);

  Future<bool> _confirmAction({
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Row(
              children: [
                Expanded(child: Text(title)),
                IconButton(
                  tooltip: 'Fechar',
                  onPressed: () => Navigator.pop(dialogContext, false),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            content: Text(message),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(confirmLabel),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _deleteMedicine(Medicine medicine) async {
    final confirmed = await _confirmAction(
      title: 'Excluir remédio?',
      message:
          'Você tem certeza que deseja excluir ${medicine.name} do cadastro? Essa ação também removerá as doses salvas desse remédio.',
      confirmLabel: 'Excluir',
    );
    if (!confirmed) return;
    final doseIds = _doses
        .where((dose) => dose.id.contains('|${medicine.name}|'))
        .map((dose) => dose.id)
        .toList();
    setState(() {
      _medicines.remove(medicine);
      _doses.removeWhere((dose) => dose.id.contains('|${medicine.name}|'));
      _shopping.removeWhere(
        (item) => item.name.toLowerCase() == medicine.name.toLowerCase(),
      );
    });
    for (final id in doseIds) {
      await AppDatabase.doses.delete(id);
    }
    await _saveMedicines();
    await _saveShopping();
    await _updateNotifications();
  }

  Future<void> _openScanner() async {
    // Recurso reservado para uma versão futura: o botão permanece visível.
    return;
  }

  Future<void> _changePassword() async {
    final controller = TextEditingController();
    final confirmation = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Trocar senha'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Nova senha'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: confirmation,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Confirme a nova senha',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.length < 6 ||
                  controller.text != confirmation.text)
                return;
              Navigator.pop(dialogContext, true);
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    final newPassword = controller.text;
    controller.dispose();
    confirmation.dispose();
    if (result == true) {
      await _saveActiveUser({'password': newPassword});
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Senha alterada.')));
    }
  }

  Future<void> _showSettings() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * .88,
            ),
            decoration: BoxDecoration(
              color: Theme.of(sheetContext).colorScheme.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(30),
              ),
            ),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              shrinkWrap: true,
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF5548C8), Color(0xFF2D73CC)],
                    ),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Column(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: (details) {
                          if ((details.primaryDelta ?? 0) > 2) {
                            Navigator.of(sheetContext).pop();
                          }
                        },
                        child: SizedBox(
                          width: double.infinity,
                          height: 40,
                          child: Center(
                            child: Container(
                              width: 42,
                              height: 4,
                              decoration: BoxDecoration(
                                color: Colors.white54,
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            alignment: Alignment.center,
                            decoration: const BoxDecoration(
                              color: Color(0x33FFFFFF),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.tune_rounded,
                              color: Colors.white,
                              size: 28,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Configurações',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 24,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  'Personalize sua experiência',
                                  style: TextStyle(
                                    color: Colors.white.withOpacity(.78),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Conta ativa: $_username',
                                  style: TextStyle(
                                    color: Colors.white.withOpacity(.78),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'PREFERÊNCIAS',
                  style: TextStyle(
                    color: Theme.of(sheetContext).colorScheme.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: .6,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: Theme.of(sheetContext).colorScheme.surfaceContainer,
                    border: Border.all(
                      color: Theme.of(sheetContext).colorScheme.outlineVariant,
                    ),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: ListTileTheme(
                    data: const ListTileThemeData(
                      minTileHeight: 72,
                      contentPadding: EdgeInsets.symmetric(horizontal: 16),
                    ),
                    child: Column(
                      children: [
                        SwitchListTile(
                          value: _reminders && _notificationsAllowed,
                          title: const Text('Notificações'),
                          subtitle: const Text('Receber lembretes das doses'),
                          secondary: const Icon(
                            Icons.notifications_active_outlined,
                          ),
                          onChanged: (value) async {
                            if (!value) {
                              setSheetState(() => _reminders = false);
                              setState(() => _reminders = false);
                              await _saveActiveUser({'reminders': false});
                              await _updateNotifications();
                              return;
                            }
                            final enabled = await NotificationService
                              .requestNotificationPermission();
                            if (!enabled) {
                              setSheetState(() => _reminders = false);
                              setState(() => _reminders = false);
                              await _saveActiveUser({'reminders': false});
                              await _updateNotifications();
                              _waitingForNotificationPermission = true;
                              await NotificationService.openNotificationSettings();
                              return;
                            }
                            _notificationsAllowed = true;
                            setSheetState(() => _reminders = true);
                            setState(() => _reminders = true);
                            await _saveActiveUser({'reminders': true});
                            await _updateNotifications();
                          },
                        ),
                        SwitchListTile(
                          value: appThemeMode.value == ThemeMode.dark,
                          title: const Text('Modo escuro'),
                          secondary: const Icon(Icons.dark_mode_outlined),
                          onChanged: (value) async {
                            appThemeMode.value = value
                                ? ThemeMode.dark
                                : ThemeMode.light;
                            await _saveActiveUser({'dark_mode': value});
                            setSheetState(() {});
                          },
                        ),
                        SwitchListTile(
                          value: _alarmsAllowed,
                          title: const Text('Alarmes'),
                          subtitle: const Text('Permitir alarmes exatos das doses'),
                          secondary: const Icon(Icons.alarm_on_outlined),
                          onChanged: (value) async {
                            if (!value) {
                              setSheetState(() => _alarmsAllowed = false);
                              setState(() => _alarmsAllowed = false);
                              await _updateNotifications();
                              return;
                            }
                            final enabled = await NotificationService
                                .requestAlarmPermission();
                            if (enabled) {
                              setSheetState(() => _alarmsAllowed = true);
                              setState(() => _alarmsAllowed = true);
                              await _updateNotifications();
                            } else {
                              setSheetState(() => _alarmsAllowed = false);
                              setState(() => _alarmsAllowed = false);
                              _waitingForAlarmPermission = true;

                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  'CONTA E AJUDA',
                  style: TextStyle(
                    color: Theme.of(sheetContext).colorScheme.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: .6,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: Theme.of(sheetContext).colorScheme.surfaceContainer,
                    border: Border.all(
                      color: Theme.of(sheetContext).colorScheme.outlineVariant,
                    ),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: ListTileTheme(
                    data: const ListTileThemeData(
                      minTileHeight: 68,
                      contentPadding: EdgeInsets.symmetric(horizontal: 16),
                    ),
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.lock_reset_outlined),
                          title: const Text('Trocar senha'),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () {
                            Navigator.pop(sheetContext);
                            _changePassword();
                          },
                        ),
                        ListTile(
                          leading: const Icon(Icons.help_outline_rounded),
                          title: const Text('Esqueci a senha'),
                          onTap: () => _showBetaMessage(
                            'A recuperação de senha sem frase será adicionada em breve.',
                          ),
                        ),
                        ListTile(
                          leading: const Icon(Icons.menu_book_outlined),
                          title: const Text('Tutorial'),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _showTutorial(),
                        ),
                        const ListTile(
                          leading: Icon(Icons.qr_code_scanner_rounded),
                          title: Text('Escanear código do remédio'),
                          subtitle: Text('Em breve'),
                          enabled: false,
                        ),
                        ListTile(
                          leading: const Icon(Icons.volume_up_outlined),
                          title: const Text('Som do alarme'),
                          onTap: () => _showBetaMessage(
                            'A escolha do som do alarme está na versão beta.',
                          ),
                        ),
                        ListTile(
                          leading: const Icon(Icons.rate_review_outlined),
                          title: const Text('Feedback'),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _showBetaMessage(
                            'O envio de feedback será adicionado em breve.',
                          ),
                        ),
                        ListTile(
                          leading: const Icon(Icons.science_outlined),
                          title: const Text('Beta'),
                          onTap: () => _showBetaMessage(
                            'Você está na versão beta, espera os desenvolvedores adicionar essa função.',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showBetaMessage(String message) {
    Navigator.of(context).maybePop();
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _showTutorial() => showDialog<void>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('Como usar o Dose Certa'),
      content: const Text(
        'Deslize entre Hoje, Remédios e Relatórios. Cadastre um remédio, defina nome, horário e data, e marque cada dose quando tomar.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Entendi'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leadingWidth: 68,
      leading: Padding(
        padding: const EdgeInsets.only(left: 18, top: 5, bottom: 5),
        child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF7468EC), Color(0xFF5145B9)],
            ),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.favorite_rounded,
            color: Colors.white,
            size: 20,
          ),
        ),
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Olá, $_username',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
          ),
          const Text(
            'Dose Certa',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: 'Notificações',
          onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Lembretes ativos para hoje.')),
          ),
          icon: const Icon(Icons.notifications_none_rounded),
        ),
        PopupMenuButton<String>(
          tooltip: 'Conta',
          onSelected: (value) async {
            if (value == 'configuracoes') {
              await _showSettings();
              return;
            }
            if (value == 'apagar') {
              final confirmed = await _confirmAction(
                title: 'Apagar conta e dados?',
                message:
                    'Você tem certeza que deseja apagar sua conta e todos os seus dados? Essa ação não pode ser desfeita.',
                confirmLabel: 'Apagar tudo',
              );
              if (!confirmed) return;
              final username = AppDatabase.activeUsername;
              final usernames = List<String>.from(
                AppDatabase.account.get('usernames', defaultValue: <String>[])
                    as List,
              )..remove(username);
              await AppDatabase.account.put('usernames', usernames);
              await AppDatabase.account.delete('user:$username:name');
              await AppDatabase.account.delete('user:$username:password');
              await AppDatabase.account.delete('user:$username:dark_mode');
              await AppDatabase.account.delete('user:$username:reminders');
              for (final key
                  in AppDatabase.medicines.keys
                      .where((key) => key.toString().startsWith('$username|'))
                      .toList()) {
                await AppDatabase.medicines.delete(key);
              }
              for (final key
                  in AppDatabase.doses.keys
                      .where((key) => key.toString().startsWith('$username|'))
                      .toList()) {
                await AppDatabase.doses.delete(key);
              }
              for (final key
                  in AppDatabase.shopping.keys
                      .where((key) => key.toString().startsWith('$username|'))
                      .toList()) {
                await AppDatabase.shopping.delete(key);
              }
              await AppDatabase.account.delete('active_user');
              await AppDatabase.account.put('logged_in', false);
              if (context.mounted)
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const LoginPage()),
                  (route) => false,
                );
              return;
            }
            if (value != 'sair') return;
            await AppDatabase.account.put('logged_in', false);
            if (context.mounted)
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const LoginPage()),
                (route) => false,
              );
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'configuracoes', child: Text('Configurações')),
            PopupMenuItem(value: 'sair', child: Text('Sair da conta')),
            PopupMenuItem(value: 'apagar', child: Text('Apagar conta e dados')),
          ],
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: FutureBuilder<void>(
      future: _load,
      builder: (context, snapshot) =>
          snapshot.connectionState == ConnectionState.waiting
          ? const Center(child: CircularProgressIndicator())
          : GestureDetector(
              onHorizontalDragEnd: (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (velocity < -150 && _page < 3) setState(() => _page++);
                if (velocity > 150 && _page > 0) setState(() => _page--);
              },
              child: IndexedStack(
                index: _page,
                children: [
                  _dashboard(),
                  _medicinesPage(),
                  _shoppingPage(),
                  _reportPage(),
                ],
              ),
            ),
    ),
    bottomNavigationBar: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 7, bottom: 2),
          child: Text(
            AppCredits.footer,
            style: TextStyle(
              fontSize: 10,
              color: Color(0xFF9691AB),
              letterSpacing: .1,
            ),
          ),
        ),
        NavigationBar(
          selectedIndex: _page,
          onDestinationSelected: (index) => setState(() => _page = index),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.grid_view_rounded),
              selectedIcon: Icon(Icons.dashboard_rounded),
              label: 'Hoje',
            ),
            NavigationDestination(
              icon: Icon(Icons.medication_outlined),
              selectedIcon: Icon(Icons.medication_rounded),
              label: 'Remédios',
            ),
            NavigationDestination(
              icon: Icon(Icons.shopping_bag_outlined),
              selectedIcon: Icon(Icons.shopping_bag_rounded),
              label: 'Compras',
            ),
            NavigationDestination(
              icon: Icon(Icons.insights_outlined),
              selectedIcon: Icon(Icons.insights_rounded),
              label: 'Relatórios',
            ),
          ],
        ),
      ],
    ),
  );

  Widget _dashboard() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
    children: [
      _nextDose(),
      if (_doses.isNotEmpty) ...[const SizedBox(height: 12), _todayProgress()],
      const SizedBox(height: 26),
      _section(
        _medicines.isEmpty ? 'Comece sua rotina' : 'Suas próximas doses',
        _medicines.isEmpty ? '' : 'Ver todas',
        _medicines.isEmpty ? null : () => setState(() => _page = 1),
      ),
      const SizedBox(height: 10),
      if (_doses.isEmpty) _emptyRoutineCard() else _doseList(),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: _addMedicine,
        icon: const Icon(Icons.add_rounded),
        label: Text(
          _medicines.isEmpty
              ? 'Cadastrar primeiro remédio'
              : 'Cadastrar novo remédio',
        ),
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(58),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
      ),
    ],
  );

  Widget _todayProgress() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Row(
      children: [
        Icon(
          Icons.check_circle_outline_rounded,
          color: Theme.of(context).colorScheme.primary,
          size: 21,
        ),
        const SizedBox(width: 10),
        Text(
          '$_taken de ${_doses.length} doses tomadas hoje',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const Spacer(),
        Text(
          '${_doses.isEmpty ? 0 : ((_taken / _doses.length) * 100).round()}%',
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );

  Widget _emptyRoutineCard() => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Row(
      children: [
        Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.calendar_today_rounded,
            color: Theme.of(context).colorScheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Cadastre um remédio para começar.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Acompanhe horários e doses em um só lugar.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _doseRow(Dose dose) {
    final medicine = _medicineForDose(dose);
    if (medicine == null) {
      return const SizedBox.shrink();
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 50,
            height: 50,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(15),
            ),
            child: Icon(
              Icons.medication_rounded,
              color: Theme.of(context).colorScheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dose.time,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  medicine.name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  medicine.detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          if (dose.taken)
            Icon(
              Icons.check_circle_rounded,
              color: Theme.of(context).colorScheme.secondary,
              size: 24,
            )
          else
            TextButton.icon(
              onPressed: () => _setDose(dose, true),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('Tomei'),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.primary,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
        ],
      ),
    );
  }

  int _timeInMinutes(String value) {
    final normalized = value.trim().toUpperCase();
    final isPm = normalized.contains('PM');
    final isAm = normalized.contains('AM');
    final parts = normalized.replaceAll(RegExp(r'[^0-9:]'), '').split(':');
    var hour = int.tryParse(parts.first) ?? 0;
    final minute = int.tryParse(parts.last) ?? 0;
    if (isPm && hour < 12) hour += 12;
    if (isAm && hour == 12) hour = 0;
    return hour * 60 + minute;
  }

  Dose? _nextPendingDose() {
    final pending = _doses.where((dose) => !dose.taken).toList();
    if (pending.isEmpty) return null;
    final now = DateTime.now();
    final currentMinutes = now.hour * 60 + now.minute;
    pending.sort((first, second) {
      final firstDistance = (currentMinutes - _timeInMinutes(first.time)).abs();
      final secondDistance = (currentMinutes - _timeInMinutes(second.time))
          .abs();
      return firstDistance.compareTo(secondDistance);
    });
    return pending.first;
  }

  Widget _doseList() => Container(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Column(
      children: [
        for (var index = 0; index < _doses.take(4).length; index++) ...[
          _doseRow(_doses.take(4).elementAt(index)),
          if (index < _doses.take(4).length - 1)
            Divider(
              height: 1,
              indent: 78,
              endIndent: 14,
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
        ],
      ],
    ),
  );

  Widget _section(String title, String action, [VoidCallback? onTap]) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(
        title,
        style: TextStyle(
          fontSize: 19,
          fontWeight: FontWeight.w800,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
      if (onTap != null)
        TextButton(onPressed: onTap, child: Text(action))
      else if (action.isNotEmpty)
        Text(
          action,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
    ],
  );

  Widget _nextDose() {
    if (_medicines.isEmpty) {
      return Container(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF6659D9), Color(0xFF2D73CC)],
          ),
          borderRadius: BorderRadius.circular(26),
          boxShadow: const [
            BoxShadow(
              color: Color(0x306256D9),
              blurRadius: 22,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: Color(0x33FFFFFF),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.medication_rounded,
                    color: Colors.white,
                    size: 30,
                  ),
                ),
                const SizedBox(width: 14),
                const Expanded(
                  child: Text(
                    'Próxima dose',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  _todayLabel,
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Nenhuma dose programada',
              style: TextStyle(
                color: Colors.white,
                fontSize: 23,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 5),
            const Text(
              'Cadastre seu primeiro remédio para montar sua agenda.',
              style: TextStyle(color: Colors.white70, fontSize: 14),
            ),
          ],
        ),
      );
    }

    final dose = _nextPendingDose();
    if (dose == null) {
      return Container(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF6659D9), Color(0xFF2D73CC)],
          ),
          borderRadius: BorderRadius.circular(26),
        ),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Próxima dose',
              style: TextStyle(color: Colors.white70, fontSize: 16),
            ),
            SizedBox(height: 12),
            Text(
              'Todas as doses registradas',
              style: TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            SizedBox(height: 5),
            Text(
              'Sua rotina de hoje está em dia.',
              style: TextStyle(color: Colors.white70),
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF6659D9), Color(0xFF2D73CC)],
        ),
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [
          BoxShadow(
            color: Color(0x306256D9),
            blurRadius: 22,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Color(0x33FFFFFF),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(Icons.schedule_rounded, color: Colors.white),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Dose programada',
                      style: TextStyle(
                        color: Colors.white70,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                dose.time,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _medicineTile(Medicine medicine) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(22),
      boxShadow: const [
        BoxShadow(
          color: Color(0x100F423C),
          blurRadius: 16,
          offset: Offset(0, 6),
        ),
      ],
    ),
    child: Row(
      children: [
        Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: medicine.color,
            borderRadius: BorderRadius.circular(13),
          ),
          child: const Icon(Icons.medication_rounded, color: Color(0xFF6256D9)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                medicine.name,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                medicine.detail,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              tooltip: 'Editar medicamento',
              onPressed: () => _editMedicine(medicine),
              icon: const Icon(Icons.edit_outlined, size: 19),
              visualDensity: VisualDensity.compact,
            ),
            IconButton(
              tooltip: 'Excluir medicamento',
              onPressed: () => _deleteMedicine(medicine),
              icon: const Icon(Icons.delete_outline_rounded, size: 19),
              visualDensity: VisualDensity.compact,
            ),
            Text(
              '${medicine.stock}',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
            ),
            Text(
              'comprimidos',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _medicinesPage() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
    children: [
      Text(
        'Meus remédios',
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w800,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        'Acompanhe sua receita e seu estoque.',
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: 18),
      if (_medicines.isNotEmpty) _medicineOverview(),
      if (_medicines.isNotEmpty) const SizedBox(height: 22),
      if (_medicines.isEmpty)
        _emptyMedicinesCard()
      else
        ..._medicines.map(
          (medicine) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _medicineTile(medicine),
              Text(
                'Horários: ${medicine.schedule.join('  •  ')}  •  ${medicine.packageType}',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              Text(
                '${medicine.dailyUnits} comprimido(s) por dia  •  Tratamento até ${_date(medicine.treatmentEnd)}',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              if (medicine.endsEarly)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'Aviso: o estoque acaba em ${_date(medicine.stockEnd)}, antes do fim do tratamento.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onErrorContainer,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              const SizedBox(height: 14),
            ],
          ),
        ),
      const SizedBox(height: 6),
      FilledButton.icon(
        onPressed: _addMedicine,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Cadastrar novo remédio'),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
      ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: _openScanner,
        icon: const Icon(Icons.qr_code_scanner_rounded),
        label: const Text('Escanear código de barras'),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
      ),
    ],
  );

  Widget _emptyMedicinesCard() => Container(
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Column(
      children: [
        Container(
          width: 68,
          height: 68,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.medication_liquid_rounded,
            size: 36,
            color: Theme.of(context).colorScheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Nenhum remédio cadastrado',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 7),
        Text(
          'Cadastre seu primeiro tratamento para acompanhar estoque, horários e datas.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            height: 1.35,
          ),
        ),
      ],
    ),
  );

  Widget _medicineOverview() {
    final totalStock = _medicines.fold<int>(
      0,
      (total, medicine) => total + medicine.stock,
    );
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF5548C8), Color(0xFF2D73CC)],
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x2D5548C8),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          const Icon(Icons.medication_rounded, color: Colors.white, size: 34),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Tratamentos ativos',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
                Text(
                  '${_medicines.length} ${_medicines.length == 1 ? 'remédio' : 'remédios'}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              const Text(
                'Em estoque',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              Text(
                '$totalStock',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _shoppingPage() {
    final pending = _shopping.where((item) => !item.completed).length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Lista de compras',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    pending == 0
                        ? 'Tudo certo por aqui.'
                        : '$pending ${pending == 1 ? 'remédio pendente' : 'remédios pendentes'}',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton.filled(
              tooltip: 'Adicionar remédio',
              onPressed: _addManualShoppingItem,
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF6A45C7), Color(0xFF1565A8)],
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: Color(0x33FFFFFF),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.shopping_bag_rounded,
                  color: Colors.white,
                  size: 29,
                ),
              ),
              const SizedBox(width: 15),
              Expanded(
                child: Text(
                  _shopping.isEmpty
                      ? 'Sua lista está pronta para receber remédios.'
                      : 'Marque cada item quando fizer a compra.',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        if (_shopping.isEmpty)
          Container(
            padding: const EdgeInsets.all(26),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.checklist_rounded,
                  size: 48,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 13),
                const Text(
                  'Nenhum remédio na lista',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 7),
                Text(
                  'Quando o estoque acabar, ele aparecerá aqui automaticamente.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          )
        else
          ..._shopping.map(
            (item) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 5,
                ),
                leading: Checkbox(
                  value: item.completed,
                  onChanged: (value) async {
                    setState(() => item.completed = value ?? false);
                    await _saveShopping();
                  },
                ),
                title: Text(
                  item.name,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    decoration: item.completed
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                subtitle: Text(item.detail),
                trailing: IconButton(
                  tooltip: 'Remover da lista',
                  onPressed: () async {
                    setState(() => _shopping.remove(item));
                    await _saveShopping();
                  },
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ),
            ),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _addManualShoppingItem,
          icon: const Icon(Icons.add_rounded),
          label: const Text('Adicionar outro remédio'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
        ),
      ],
    );
  }

  Widget _reportPage() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
    children: [
      Text(
        'Relatório',
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w800,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        'Seu histórico de adesão ao tratamento.',
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: 18),
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF7568EE), Color(0xFF4E43AB)],
          ),
          borderRadius: BorderRadius.circular(25),
          boxShadow: const [
            BoxShadow(
              color: Color(0x306256D9),
              blurRadius: 20,
              offset: Offset(0, 9),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 54,
              height: 54,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: Color(0x33FFFFFF),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.insights_rounded,
                color: Colors.white,
                size: 28,
              ),
            ),
            const SizedBox(width: 15),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Resumo de hoje',
                    style: TextStyle(color: Colors.white70),
                  ),
                  Text(
                    _doses.isEmpty
                        ? 'Sem doses registradas'
                        : '$_taken de ${_doses.length} doses concluídas',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    _doses.isEmpty
                        ? 'Cadastre um remédio para acompanhar.'
                        : '${_doses.isEmpty ? 0 : ((_taken / _doses.length) * 100).round()}% de adesão hoje',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 22),
      if (_medicines.isEmpty) _emptyReportCard(),
      if (_medicines.isNotEmpty)
        Text(
          'Visão dos tratamentos',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      if (_medicines.isNotEmpty) const SizedBox(height: 10),
      ..._medicines.map(
        (medicine) => Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(22),
            boxShadow: const [
              BoxShadow(
                color: Color(0x100F423C),
                blurRadius: 16,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.medication_rounded,
                      color: Color(0xFF6256D9),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      medicine.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 17,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                '${medicine.dailyUnits} comprimido(s) por dia',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                'Receita até ${_date(medicine.treatmentEnd)}',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              Text(
                'Estoque previsto até ${_date(medicine.stockEnd)}',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              if (medicine.endsEarly)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Atenção: o estoque acaba em ${_date(medicine.stockEnd)}.',
                      style: const TextStyle(
                        color: Color(0xFFB64D44),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      if (_doses.isNotEmpty)
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(24),
            boxShadow: const [
              BoxShadow(
                color: Color(0x100F423C),
                blurRadius: 18,
                offset: Offset(0, 7),
              ),
            ],
          ),
          child: Column(
            children: [
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Doses de hoje',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
                ),
              ),
              const SizedBox(height: 6),
              ..._doses.map(
                (dose) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    dose.taken
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    color: dose.taken
                        ? const Color(0xFF168572)
                        : Colors.black26,
                  ),
                  title: Text('Dose das ${dose.time}'),
                  subtitle: Text(dose.taken ? 'Tomado' : 'Pendente'),
                  trailing: dose.taken
                      ? const Text(
                          'Registrado',
                          style: TextStyle(
                            color: Color(0xFF168572),
                            fontSize: 12,
                          ),
                        )
                      : TextButton(
                          onPressed: () => _setDose(dose, true),
                          child: const Text('Tomei'),
                        ),
                ),
              ),
            ],
          ),
        ),
      if (_doses.isNotEmpty) const SizedBox(height: 12),
      if (_doses.isNotEmpty)
        SwitchListTile(
          value: _reminders && _notificationsAllowed,
          onChanged: (value) async {
            if (!value) {
              setState(() => _reminders = false);
              await _saveActiveUser({'reminders': false});
              await _updateNotifications();
              return;
            }
            final enabled = await NotificationService
              .requestNotificationPermission();
            if (!enabled) {
              setState(() => _reminders = false);
              await _saveActiveUser({'reminders': false});
              await _updateNotifications();
              _waitingForNotificationPermission = true;
              await NotificationService.openNotificationSettings();
              return;
            }
            _notificationsAllowed = true;
            setState(() => _reminders = true);
            await _saveActiveUser({'reminders': true});
            await _updateNotifications();
          },
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: const Text(
            'Lembretes ativos',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: const Text('Receba um aviso no horário da dose.'),
          secondary: const Icon(
            Icons.notifications_active_outlined,
            color: Color(0xFF147D78),
          ),
        ),
    ],
  );

  Widget _emptyReportCard() => Container(
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Column(
      children: [
        Icon(
          Icons.insights_rounded,
          size: 46,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 14),
        Text(
          'Seu relatório aparecerá aqui',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 7),
        Text(
          'Cadastre um remédio e registre suas doses para acompanhar sua evolução.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            height: 1.35,
          ),
        ),
      ],
    ),
  );
}

class BarcodeScannerPage extends StatefulWidget {
  const BarcodeScannerPage({super.key});

  @override
  State<BarcodeScannerPage> createState() => _BarcodeScannerPageState();
}

class _BarcodeScannerPageState extends State<BarcodeScannerPage> {
  bool _found = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Escanear remédio')),
    body: Stack(
      fit: StackFit.expand,
      children: [
        MobileScanner(
          onDetect: (capture) {
            if (_found || capture.barcodes.isEmpty) return;
            final code = capture.barcodes.first.rawValue;
            if (code == null || code.isEmpty) return;
            _found = true;
            Navigator.of(context).pop(code);
          },
        ),
        Center(
          child: Container(
            width: 280,
            height: 150,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white, width: 3),
              borderRadius: BorderRadius.circular(18),
            ),
          ),
        ),
        const Positioned(
          left: 24,
          right: 24,
          bottom: 32,
          child: Text(
            'Aponte a câmera para o código de barras do remédio.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}

class _MedicineSheet extends StatefulWidget {
  const _MedicineSheet({
    required this.name,
    required this.detail,
    required this.packages,
    required this.units,
    required this.daily,
    required this.endDate,
    required this.times,
    this.initialPackage,
    this.title = 'Novo remédio',
  });
  final TextEditingController name;
  final TextEditingController detail;
  final TextEditingController packages;
  final TextEditingController units;
  final TextEditingController daily;
  final DateTime? endDate;
  final List<TimeOfDay> times;
  final String? initialPackage;
  final String title;

  @override
  State<_MedicineSheet> createState() => _MedicineSheetState();
}

class _MedicineSheetState extends State<_MedicineSheet> {
  final _formKey = GlobalKey<FormState>();
  int _step = 0;
  String _package = 'Caixa';
  final _timeFields = <TimeOfDay?>[];
  DateTime? _endDate;
  String? _scheduleError;

  @override
  void initState() {
    super.initState();
    _package = widget.initialPackage ?? 'Caixa';
    _timeFields.addAll(widget.times);
    _endDate = widget.endDate;
  }

  void _syncTimeFields(String value) {
    final count = int.tryParse(value) ?? 0;
    if (count > 100) {
      widget.daily.value = widget.daily.value.copyWith(
        text: '100',
        selection: const TextSelection.collapsed(offset: 3),
      );
      _syncTimeFields('100');
      return;
    }
    if (count <= 0) {
      setState(() => _timeFields.clear());
      return;
    }
    setState(() {
      while (_timeFields.length < count) _timeFields.add(null);
      if (_timeFields.length > count) {
        _timeFields.removeRange(count, _timeFields.length);
      }
    });
  }

  Future<void> _pickTime(int index) async {
    final selected = await showTimePicker(
      context: context,
      initialTime: _timeFields[index] ?? TimeOfDay.now(),
    );
    if (selected != null && mounted) {
      setState(() {
        _timeFields[index] = selected;
        _scheduleError = null;
      });
    }
  }

  Future<void> _pickEndDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _endDate ?? DateTime.now().add(const Duration(days: 1)),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (selected != null && mounted) setState(() => _endDate = selected);
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.fromLTRB(
      20,
      14,
      20,
      MediaQuery.of(context).viewInsets.bottom + 20,
    ),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
    ),
    child: SingleChildScrollView(
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 46,
                height: 5,
                decoration: BoxDecoration(
                  color: const Color(0xFFB6CCC7),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF5548C8), Color(0xFF2D73CC)],
                ),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                children: [
                  const Icon(Icons.medication_rounded, color: Colors.white, size: 32),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Vamos preencher os dados por etapas.',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Etapa ${_step + 1} de 3',
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(value: (_step + 1) / 3, minHeight: 7),
            ),
            const SizedBox(height: 18),
            if (_step == 0) ...[
              _formSectionTitle('Identificação'),
              const SizedBox(height: 10),
              TextFormField(
                controller: widget.name,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Nome do remédio *',
                  prefixIcon: Icon(Icons.medication_outlined),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Informe o nome do remédio'
                    : null,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: widget.detail,
                decoration: const InputDecoration(
                  labelText: 'Dosagem e instruções (opcional)',
                  prefixIcon: Icon(Icons.description_outlined),
                ),
              ),
            ],
            if (_step == 1) ...[
              _formSectionTitle('Embalagem e quantidade'),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: _package,
                decoration: const InputDecoration(
                  labelText: 'Tipo de embalagem',
                  prefixIcon: Icon(Icons.inventory_2_outlined),
                ),
                items: const [
                  DropdownMenuItem(value: 'Caixa', child: Text('Caixa')),
                  DropdownMenuItem(value: 'Cartela', child: Text('Cartela')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _package = value);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: widget.packages,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Quantidade de $_package *',
                  prefixIcon: const Icon(Icons.inventory_2_outlined),
                ),
                validator: _positiveNumberValidator,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: widget.units,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Comprimidos por embalagem *',
                  prefixIcon: Icon(Icons.medication_outlined),
                ),
                validator: _positiveNumberValidator,
              ),
            ],
            if (_step == 2) ...[
              _formSectionTitle('Uso, horários e data'),
              const SizedBox(height: 10),
              TextFormField(
                controller: widget.daily,
                keyboardType: TextInputType.number,
                onChanged: _syncTimeFields,
                decoration: const InputDecoration(
                  labelText: 'Comprimidos por dia *',
                  prefixIcon: Icon(Icons.today_outlined),
                ),
                validator: _dailyNumberValidator,
              ),
              const SizedBox(height: 12),
              Text(
                'Escolha um horário para cada dose.',
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              if (_timeFields.isEmpty)
                const Text('Informe primeiro os comprimidos por dia.')
              else
                ...List.generate(
                  _timeFields.length,
                  (index) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _SchedulePicker(
                      icon: Icons.access_time_rounded,
                      label: 'Horário ${index + 1}',
                      value: _timeFields[index]?.format(context) ?? 'Selecionar horário',
                      onTap: () => _pickTime(index),
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              _SchedulePicker(
                icon: Icons.calendar_month_outlined,
                label: 'Data final do tratamento',
                value: _endDate == null
                    ? 'Selecionar data'
                    : '${_endDate!.day.toString().padLeft(2, '0')}/${_endDate!.month.toString().padLeft(2, '0')}/${_endDate!.year}',
                onTap: _pickEndDate,
              ),
            ],
            if (_scheduleError != null) ...[
              const SizedBox(height: 8),
              Text(
                _scheduleError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                if (_step > 0)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => setState(() => _step--),
                      child: const Text('Voltar'),
                    ),
                  ),
                if (_step > 0) const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: _advanceOrSave,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(56),
                    ),
                    child: Text(_step == 2 ? 'Salvar remédio' : 'Avançar'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  void _advanceOrSave() {
    if (!_formKey.currentState!.validate()) return;
    if (_step < 2) {
      setState(() => _step++);
      return;
    }
    if (_timeFields.isEmpty ||
        _timeFields.any((time) => time == null) ||
        _endDate == null) {
      setState(() => _scheduleError = 'Escolha todos os horários e a data final.');
      return;
    }
    final minutes = _timeFields
        .map((time) => time!.hour * 60 + time.minute)
        .toList();
    if (minutes.toSet().length != minutes.length) {
      setState(() => _scheduleError = 'Os horários não podem ser iguais.');
      return;
    }
    Navigator.pop(context, {
      'package': _package,
      'schedule': _timeFields.map((time) => time!.format(context)).toList(),
      'end_date': _endDate!.toIso8601String(),
    });
  }
  String? _positiveNumberValidator(String? value) {
    final number = int.tryParse(value ?? '');
    return number == null || number <= 0
        ? 'Informe um número maior que zero'
        : null;
  }

  String? _dailyNumberValidator(String? value) {
    final number = int.tryParse(value ?? '');
    if (number == null || number <= 0) {
      return 'Informe um número maior que zero';
    }
    return number > 100 ? 'O limite é de 100 comprimidos por dia' : null;
  }

  Widget _formSectionTitle(String title) => Text(
    title.toUpperCase(),
    style: TextStyle(
      color: Theme.of(context).colorScheme.primary,
      fontSize: 12,
      fontWeight: FontWeight.w800,
      letterSpacing: .7,
    ),
  );
}

class _SchedulePicker extends StatelessWidget {
  const _SchedulePicker({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary, size: 24),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
