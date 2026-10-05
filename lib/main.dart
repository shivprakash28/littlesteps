import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'app/providers.dart';
import 'app/theme.dart';
import 'l10n/app_localizations.dart';
import 'features/auth/auth_screens.dart';
import 'features/parent/parent_shell.dart';
import 'features/merchant/merchant_shell.dart';
import 'data/models/models.dart';

void main() => runApp(const ProviderScope(child: ChildVaccinationApp()));

class ChildVaccinationApp extends ConsumerStatefulWidget {
  const ChildVaccinationApp({super.key});
  @override
  ConsumerState<ChildVaccinationApp> createState() =>
      _ChildVaccinationAppState();
}

class _ChildVaccinationAppState extends ConsumerState<ChildVaccinationApp> {
  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(appControllerProvider.notifier).initialize(),
    ).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appControllerProvider);
    final themeMode = switch (state.reminders.themeMode) {
      'system' => ThemeMode.system,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.light,
    };
    return MaterialApp(
      title: 'Child Vaccination Schedule Tracker',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      locale: Locale(state.language),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: TextScaler.linear(
              state.reminders.largeText ? 1.18 : 1.0,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const _AppGate(),
    );
  }
}

class _AppGate extends ConsumerStatefulWidget {
  const _AppGate();
  @override ConsumerState<_AppGate> createState()=>_AppGateState();
}

class _AppGateState extends ConsumerState<_AppGate> with WidgetsBindingObserver {
  bool _locked=false, _checked=false;
  final _pin=TextEditingController();
  @override void initState(){super.initState(); WidgetsBinding.instance.addObserver(this);}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);_pin.dispose();super.dispose();}
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.inactive || state==AppLifecycleState.paused || state==AppLifecycleState.hidden){
      final user=ref.read(appControllerProvider).user;
      if(user?.role==UserRole.parent) ref.read(appLockServiceProvider).enabled.then((enabled){if(enabled&&mounted)setState(()=>_locked=true);});
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appControllerProvider);
    if (!state.ready) return const _SplashScreen();
    final user = state.user;
    if (user == null) return const WelcomeScreen();
    if(user.role==UserRole.parent && !_checked){_checked=true; WidgetsBinding.instance.addPostFrameCallback((_) async {if(!mounted)return; final enabled=await ref.read(appLockServiceProvider).enabled; if(enabled&&mounted)setState(()=>_locked=true);});}
    if(user.role==UserRole.parent && _locked) return Scaffold(body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:360),child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[const Icon(Icons.lock_outline,size:56,color:AppTheme.primary),const SizedBox(height:16),const Text('LittleSteps is locked',style:TextStyle(fontSize:22,fontWeight:FontWeight.w700)),const SizedBox(height:8),const Text('Enter your 6-digit app PIN to continue.',textAlign:TextAlign.center),const SizedBox(height:18),TextField(controller:_pin,keyboardType:TextInputType.number,obscureText:true,maxLength:6,decoration:const InputDecoration(labelText:'App PIN'),onSubmitted:(_)=>_unlock()),const SizedBox(height:8),FilledButton(onPressed:_unlock,child:const Text('Unlock'))])))));
    return user.role == UserRole.parent
        ? const ParentShell()
        : const MerchantShell();
  }
  Future<void> _unlock() async {if(await ref.read(appLockServiceProvider).verify(_pin.text)){_pin.clear();if(mounted)setState(()=>_locked=false);}else if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Incorrect PIN.')));}
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();
  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _AppMark(size: 72),
          SizedBox(height: 18),
          Text(
            'LittleSteps',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: AppTheme.ink,
            ),
          ),
          SizedBox(height: 18),
          SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppTheme.primary,
            ),
          ),
        ],
      ),
    ),
  );
}

class _AppMark extends StatelessWidget {
  const _AppMark({this.size = 46});
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: const Color(0xFFEAF3EA),
      borderRadius: BorderRadius.circular(size * .3),
    ),
    child: Icon(
      Icons.health_and_safety_rounded,
      color: AppTheme.primary,
      size: size * .55,
    ),
  );
}
