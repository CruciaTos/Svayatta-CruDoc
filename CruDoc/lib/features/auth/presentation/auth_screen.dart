import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import 'package:doctor_management_app/core/widgets/legal_links_row.dart';

import 'package:go_router/go_router.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/auth_service.dart';
import 'package:doctor_management_app/core/services/demo_data_seeder.dart';
import 'package:doctor_management_app/core/services/demo_session_service.dart';
import 'package:doctor_management_app/core/services/device_session_service.dart';
import 'package:doctor_management_app/core/services/firestore_account_reset.dart';
import 'package:doctor_management_app/core/startup/startup_cover.dart';
import 'package:doctor_management_app/core/utils/doctor_feature_guard.dart';
import 'package:doctor_management_app/features/auth/presentation/phone_auth_sheet.dart';
import 'package:doctor_management_app/features/onboarding/presentation/onboarding_flow.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  late final AuthService _authService = AuthService();

  /// One sign-in screen on phone and desktop; "Sign up" switches the form
  /// in place.
  _AuthMode _mobileMode = _AuthMode.login;

  /// First launch: the form opens on Sign up (onboarding comes after the
  /// account exists). Null while the flag loads.
  bool? _getStarted;
  static const _kSeenGetStarted = 'seen_get_started';
  bool _obscurePassword = true;

  /// Sign up leads with Google, Apple and phone; the email form opens
  /// only when asked for.
  bool _emailForm = false;
  bool _isLoading = false;

  /// A sign-in problem, or a confirmation ("reset link sent"), shown in
  /// the card above the button.
  String? _notice;
  bool _noticeIsError = true;
  bool _rememberMe = true;
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();

  // Form Controllers
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _nameController = TextEditingController();
  final _passwordFocus = FocusNode();
  final _form = GlobalKey<FormState>();

  /// Loose shape check (name@domain.tld): allows plus addresses and long
  /// endings like .health or .clinic. Firebase does the real check.
  static final _emailShape = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@.]{2,}$');

  @override
  void initState() {
    super.initState();
    // Signing in is the first screen: the opening splash may fade over it.
    WidgetsBinding.instance.addPostFrameCallback((_) => StartupCover.release());
    _loadRememberedCredentials();
    _secureStorage
        .read(key: _kSeenGetStarted)
        .then((v) => v == 'true', onError: (_) => false)
        .then((seen) {
          if (!seen) {
            _secureStorage
                .write(key: _kSeenGetStarted, value: 'true')
                .catchError((_) {});
          }
          if (mounted) {
            setState(() {
              _getStarted = !seen;
              if (!seen) _mobileMode = _AuthMode.signup;
            });
          }
        });

    // Clean empty text controllers by default
  }

  Future<void> _loadRememberedCredentials() async {
    try {
      final savedEmail = await _secureStorage.read(key: 'remembered_email');
      final rememberFlag = await _secureStorage.read(key: 'remember_me');
      if (mounted) {
        setState(() {
          if (rememberFlag == 'true' &&
              savedEmail != null &&
              savedEmail.trim().isNotEmpty) {
            _rememberMe = true;
            _emailController.text = savedEmail.trim();
          } else {
            _rememberMe = false;
            _emailController.clear();
            _passwordController.clear();
          }
        });
      }
    } catch (e) {
      debugPrint('Remember Me read warning: $e');
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _nameController.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  /// Any email on the demo domain opens the selected specialty's shared
  /// demo account, whatever password is typed, and fills it with sample
  /// data the first time so every screen has something to show.
  static const _demoEmailDomain = '@crudoc.com';

  /// Whether Super Admin deleted or suspended this profile. Firebase Auth
  /// already refuses such a sign-in; this only picks the message.
  static bool _isTurnedOff(Map<String, dynamic> profile) =>
      profile['isDeleted'] == true ||
      const {'suspended', 'Disabled', 'Inactive'}.contains(profile['status']);

  Future<void> _enterDemo(String email) async {
    // The address picks the demo (dental@crudoc.com opens the dental one);
    // any other address on the domain keeps the last specialty used.
    final typed = email.trim().toLowerCase();
    final spec = DoctorSpecialty.all.firstWhere(
      (s) => s.demoEmail == typed,
      orElse: () => ref.read(authSpecialtyProvider),
    );
    ref.read(authSpecialtyProvider.notifier).select(spec);
    setState(() => _isLoading = true);
    User? user;
    try {
      await FirestoreAccountReset.done;
      // Sign in only. Demo accounts are made on the server, never by the
      // app: one that was deleted in Super Admin must stay gone.
      user = (await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: spec.demoEmail,
        password: DemoSessionService.demoPassword,
      )).user;
    } catch (e) {
      // Every screen reads the signed-in account, so without one the app
      // would only show loading states. Say why instead of entering.
      debugPrint('Demo account sign-in failed: $e');
      if (mounted) {
        setState(() => _isLoading = false);
        _showUserDoesNotExistDialog(
          title: 'Demo Unavailable',
          message: switch (e) {
            FirebaseAuthException(code: 'user-disabled') =>
              'This demo account has been turned off by Super Admin.',
            FirebaseAuthException(
              code: 'user-not-found' || 'invalid-credential',
            ) =>
              "This demo account doesn't exist. Ask Super Admin to set it up.",
            FirebaseAuthException(:final message?) => message,
            _ =>
              'Could not reach the demo account. Check the connection and try again.',
          },
        );
      }
      return;
    }

    if (user != null) {
      try {
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
          'uid': user.uid,
          'email': spec.demoEmail,
          'specialty': spec.label,
          'specialization': spec.label,
          // `status`/entitlements are owned by Cloud Functions now; a demo
          // account relies on the default-active treatment in the guard.
          'role': 'doctor',
          'isDemoAccount': true,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      } catch (e) {
        debugPrint('Demo profile write failed: $e');
      }
      await DemoDataSeeder.seedIfEmpty();
    }

    DemoSessionService.startDemoSession(spec);
    if (user != null) {
      await DeviceSessionService.instance.registerNewSession(user.uid);
    }
    if (_rememberMe) {
      unawaited(_secureStorage.write(key: 'remembered_email', value: email));
      unawaited(_secureStorage.write(key: 'remember_me', value: 'true'));
    }
    if (mounted) setState(() => _isLoading = false);
    _enterApp();
  }

  /// Super Admin logins are for the Super Admin panel only. The server
  /// already refuses them every clinic (rules and functions); this signs
  /// them out with a clear message instead of an app that can't load.
  Future<bool> _refusedAsSuperAdmin(User user) async {
    try {
      final claims = (await user.getIdTokenResult(true)).claims;
      if (claims?['role'] != 'superAdmin') return false;
    } catch (_) {
      return false;
    }
    await FirebaseAuth.instance.signOut();
    if (mounted) {
      setState(() => _isLoading = false);
      _showUserDoesNotExistDialog(
        title: 'Super Admin account',
        message:
            "Super Admin accounts can't be used in the clinic app. "
            'Sign in with a doctor account, or use doctor@crudoc.com for testing.',
      );
    }
    return true;
  }

  Future<void> _syncUserProfile(User user, {String? name}) async {
    try {
      final ref = FirebaseFirestore.instance.collection('users').doc(user.uid);
      final snap = await ref.get();

      String derivedName = name?.trim() ?? '';
      if (derivedName.isEmpty &&
          user.displayName != null &&
          user.displayName!.trim().isNotEmpty) {
        derivedName = user.displayName!.trim();
      }
      if (derivedName.isEmpty && user.email != null && user.email!.isNotEmpty) {
        final emailPart = user.email!.split('@').first;
        final parts = emailPart
            .split(RegExp(r'[._-]'))
            .where((p) => p.isNotEmpty);
        if (parts.isNotEmpty) {
          derivedName = parts
              .map((p) => p[0].toUpperCase() + p.substring(1).toLowerCase())
              .join(' ');
        }
      }
      if (derivedName.isEmpty) derivedName = 'Doctor';

      if (user.displayName == null || user.displayName!.isEmpty) {
        await user.updateDisplayName(derivedName);
      }

      final isStaff = snap.data()?['memberKind'] == 'staff';
      if (!snap.exists) {
        await ref.set({
          'uid': user.uid,
          'email': user.email ?? '',
          'name': derivedName,
          'displayName': derivedName,
          'role': 'doctor',
          'isDeleted': false,
          'accountCreated': FieldValue.serverTimestamp(),
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        final data = snap.data() ?? {};
        final updates = <String, dynamic>{};

        // Clinic staff (front desk, accountant…) are not doctors; marking
        // them as one also started a doctor trial for them below.
        if (data['role'] != 'doctor' && !isStaff) {
          updates['role'] = 'doctor';
        }
        // isDeleted is never touched here: only the Super Admin functions
        // set it, and signing in must not undo a delete.
        final existingName = (data['displayName'] as String?)?.trim();
        if (existingName == null || existingName.isEmpty) {
          updates['displayName'] = derivedName;
        }
        final existingDocName = (data['name'] as String?)?.trim();
        if (existingDocName == null || existingDocName.isEmpty) {
          updates['name'] = derivedName;
        }
        if (data['accountCreated'] == null) {
          updates['accountCreated'] =
              data['createdAt'] ?? FieldValue.serverTimestamp();
        }
        if (updates.isNotEmpty) {
          updates['updatedAt'] = FieldValue.serverTimestamp();
          await ref.set(updates, SetOptions(merge: true));
        }
      }

      // Auto-init trial via startDoctorTrial Cloud Function if not already set
      try {
        // Parenthesised: `a ? b?['x'] : c` parses `?[` as another `?`.
        final existingStatus = snap.exists ? (snap.data()?['status']) : null;
        if (existingStatus == null && !isStaff) {
          // CallableClient: the cloud_functions plugin has no Windows build.
          await CallableClient().call('startDoctorTrial', {
            'modules': DoctorFeatureGuard.baseModules,
          });
        }
      } catch (e) {
        debugPrint('Auto trial start notice: $e');
      }
    } catch (e) {
      debugPrint('Sync user profile warning: $e');
    }
  }

  /// Sanitizes user credentials to prevent script injection / XSS / SQLi patterns
  String _sanitizeAuthInput(String input) {
    return input
        .replaceAll(RegExp(r'<[^>]*>'), '') // Strip HTML & script tags
        .replaceAll(
          RegExp(r'[\x00-\x1F\x7F]'),
          '',
        ) // Strip non-printable control chars
        .replaceAll(RegExp(r"['\x22;\\]"), '') // Strip injection delimiters
        .trim();
  }

  void _showAuthToast(String message, {bool isError = true}) {
    if (!mounted) return;
    setState(() {
      _notice = message;
      _noticeIsError = isError;
    });
  }

  void _showUserDoesNotExistDialog({
    String title = 'User Does Not Exist',
    required String message,
  }) {
    // Show single sleek Top Toast Banner (No double dialog popup)
    _showAuthToast(message, isError: true);
  }

  void _showError(String message) {
    _showAuthToast(message, isError: true);
  }

  void _enterApp() {
    if (!mounted) return;
    context.go('/dashboard');
  }

  // ---------- Email / Password Login ----------

  Future<void> _handleEmailLogin() async {
    if (_isLoading) return; // Rate-limiting guard against double submission
    final email = _sanitizeAuthInput(_emailController.text);
    final password = _sanitizeAuthInput(_passwordController.text);

    // Check empty fields
    if (email.isEmpty || password.isEmpty) {
      _showUserDoesNotExistDialog(
        title: 'User Does Not Exist',
        message:
            'User does not exist. Please enter valid email and password credentials.',
      );
      return;
    }

    if (DemoSessionService.loginEnabled &&
        email.toLowerCase().endsWith(_demoEmailDomain)) {
      await _enterDemo(email);
      return;
    }

    // The shared demo accounts' password is in the source, so they can't
    // be used as real logins while demo login is off.
    if (!DemoSessionService.loginEnabled &&
        DoctorSpecialty.all.any((s) => s.demoEmail == email.toLowerCase())) {
      _showUserDoesNotExistDialog(
        title: 'Demo Accounts Disabled',
        message:
            'Demo accounts are turned off. Sign in with your own CruDoc account.',
      );
      return;
    }

    // Real Firebase Auth login (Strict Super Admin / Firebase Database verification)
    setState(() => _isLoading = true);
    final startTime = DateTime.now();

    try {
      // The previous person's Firestore must be gone first (Windows).
      await FirestoreAccountReset.done;
      final userCred = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email,
        password: password,
      );

      final user = userCred.user;
      if (user != null) {
        bool existsInDatabase = false;
        bool isDisabled = false;

        try {
          // 1. Direct UID lookup in Firestore 'users' database collection
          final uidDoc = await FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .get();

          if (uidDoc.exists && uidDoc.data() != null) {
            existsInDatabase = true;
            isDisabled = _isTurnedOff(uidDoc.data()!);
          } else {
            // 2. Email fallback query in 'users' database collection
            if (user.email != null && user.email!.isNotEmpty) {
              final querySnap = await FirebaseFirestore.instance
                  .collection('users')
                  .where('email', isEqualTo: user.email!.toLowerCase().trim())
                  .get();

              if (querySnap.docs.isNotEmpty) {
                existsInDatabase = true;
                isDisabled = _isTurnedOff(querySnap.docs.first.data());
              }
            }
          }
        } catch (e) {
          debugPrint('Database check warning: $e');
        }

        // Enforce timing floor (500ms) to guard against response-timing side channel attacks
        final elapsed = DateTime.now().difference(startTime).inMilliseconds;
        if (elapsed < 500) {
          await Future.delayed(Duration(milliseconds: 500 - elapsed));
        }

        // If user is marked disabled/inactive in database
        if (isDisabled) {
          await FirebaseAuth.instance.signOut();
          if (mounted) {
            _showUserDoesNotExistDialog(
              title: 'Account Disabled',
              message: 'Your account has been disabled by Super Admin.',
            );
          }
          return;
        }

        // If user does NOT exist in Firestore database
        if (!existsInDatabase) {
          await FirebaseAuth.instance.signOut();
          if (mounted) {
            _showUserDoesNotExistDialog(
              title: 'User Does Not Exist',
              message:
                  'User does not exist in database. Please contact Super Admin to create your account.',
            );
          }
          return;
        }

        // User exists in database and is active -> allow login!
        if (_rememberMe) {
          await _secureStorage.write(key: 'remembered_email', value: email);
          await _secureStorage.write(key: 'remember_me', value: 'true');
        } else {
          await _secureStorage.delete(key: 'remembered_email');
          await _secureStorage.write(key: 'remember_me', value: 'false');
        }

        if (await _refusedAsSuperAdmin(user)) return;
        await _syncUserProfile(user);
        await DeviceSessionService.instance.registerNewSession(user.uid);
        if (!mounted) return;
        _enterApp();
      } else {
        if (!mounted) return;
        _showUserDoesNotExistDialog(
          title: 'User Does Not Exist',
          message:
              'User does not exist in database. Please contact Super Admin to create your account.',
        );
      }
    } catch (e) {
      debugPrint('Login auth exception: $e');

      // Enforce timing floor (500ms) to guard against response-timing side channel attacks
      final elapsed = DateTime.now().difference(startTime).inMilliseconds;
      if (elapsed < 500) {
        await Future.delayed(Duration(milliseconds: 500 - elapsed));
      }

      if (!mounted) return;

      String errorTitle = 'Authentication Error';
      String errorMessage =
          'Unable to sign in. Please check your credentials or contact Super Admin.';

      if (e is FirebaseAuthException) {
        switch (e.code) {
          case 'user-not-found':
            errorTitle = 'User Does Not Exist';
            errorMessage =
                'User does not exist in database. Please contact Super Admin to create your account.';
            break;
          case 'wrong-password':
          case 'invalid-credential':
            errorTitle = 'Invalid Credentials';
            errorMessage =
                'Invalid email or password. Please check your credentials and try again.';
            break;
          case 'user-disabled':
            errorTitle = 'Account Disabled';
            errorMessage = 'Your account has been disabled by Super Admin.';
            break;
          case 'too-many-requests':
            errorTitle = 'Too Many Requests';
            errorMessage =
                'Too many failed login attempts. Please wait a few minutes before trying again.';
            break;
          case 'network-request-failed':
            errorTitle = 'Network Error';
            errorMessage =
                'Network connection failed. Please check your internet connection.';
            break;
          default:
            if (e.message != null && e.message!.contains('API key expired')) {
              errorTitle = 'Firebase Configuration Error';
              errorMessage =
                  'Firebase API key has expired. Please renew the API key in Firebase Console.';
            } else {
              errorMessage = e.message ?? errorMessage;
            }
        }
      }

      _showUserDoesNotExistDialog(title: errorTitle, message: errorMessage);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ---------- Email / Password Signup ----------

  Future<void> _handleEmailSignup() async {
    if (_isLoading) return; // Rate-limiting guard against double submission
    final name = _nameController.text.trim();
    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();

    if (email.isEmpty || password.isEmpty) {
      _showError('Please fill in all fields');
      return;
    }

    if (!_emailShape.hasMatch(email)) {
      _showError('Please enter a valid email address');
      return;
    }

    // Password strength check
    if (password.length < 6) {
      _showError('Password must be at least 6 characters');
      return;
    }

    setState(() => _isLoading = true);

    try {
      await FirestoreAccountReset.done;
      final credential = await FirebaseAuth.instance
          .createUserWithEmailAndPassword(email: email, password: password);
      if (credential.user != null) {
        await _syncUserProfile(credential.user!, name: name);
        await DeviceSessionService.instance.registerNewSession(
          credential.user!.uid,
        );
      }
      if (!mounted) return;
      _enterApp();
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      _showError(
        authErrorMessage(
          e,
          fallback: "Couldn't create the account. Try again.",
        ),
      );
    } catch (e) {
      debugPrint('signup failed: $e');
      if (!mounted) return;
      _showError("Couldn't create the account. Try again.");
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ---------- Google Sign-In ----------

  Future<void> _handleGoogleSignIn() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);

    try {
      await FirestoreAccountReset.done;
      final userCredential = await _authService.signInWithGoogle();
      final user = userCredential.user;
      if (user != null) {
        if (await _refusedAsSuperAdmin(user)) return;
        await DeviceSessionService.instance.registerNewSession(user.uid);
        await _syncUserProfile(user);
      }
      if (!mounted) return;
      _enterApp();
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      if (e.code == 'sign-in-cancelled') return;
      // The browser sign-in on Windows says what went wrong in plain words.
      _showError(
        e.code == 'google-desktop-failed'
            ? (e.message ?? 'Google sign-in failed')
            : 'Google sign-in failed',
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      if (!msg.contains('cancelled')) {
        _showError('Google sign-in failed');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ---------- Sign in with Apple ----------

  Future<void> _handleAppleSignIn() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);

    try {
      await FirestoreAccountReset.done;
      final userCredential = await _authService.signInWithApple();
      final user = userCredential.user;
      if (user != null) {
        if (await _refusedAsSuperAdmin(user)) return;
        await DeviceSessionService.instance.registerNewSession(user.uid);
        await _syncUserProfile(user);
      }
      if (!mounted) return;
      _enterApp();
    } on SignInWithAppleAuthorizationException catch (e) {
      if (!mounted) return;
      if (e.code == AuthorizationErrorCode.canceled) return;
      _showError('Apple sign-in failed');
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      if (e.code == 'sign-in-cancelled') return;
      _showError(e.message ?? 'Apple sign-in failed');
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().toLowerCase();
      if (!msg.contains('cancel')) {
        _showError('Apple sign-in failed');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ---------- Phone Sign-In ----------

  Future<void> _handlePhoneSignIn() async {
    if (_isLoading) return;

    final result = await showPhoneAuthSheet(context, authService: _authService);

    if (result != null) {
      final currentUser = FirebaseAuth.instance.currentUser;
      if (currentUser != null) {
        if (await _refusedAsSuperAdmin(currentUser)) return;
        await DeviceSessionService.instance.registerNewSession(currentUser.uid);
        await _syncUserProfile(currentUser);
      }
      if (mounted) {
        _enterApp();
      }
    }
  }

  // ---------- Forgot password ----------

  Future<void> _handleForgotPassword() async {
    final email = _sanitizeAuthInput(_emailController.text).toLowerCase();
    if (!email.contains('@')) {
      _showError('Enter your email above, then tap Forgot password.');
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
    } catch (_) {
      // Same answer either way: never say whether an account exists.
    }
    _showAuthToast(
      'If $email has a CruDoc account, a link to reset the password is on '
      'its way.',
      isError: false,
    );
  }

  /// Phone sign-in needs a phone: web and desktop have none.
  bool get _phoneSignInAvailable =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool get _isLogin => _mobileMode == _AuthMode.login;

  void _switchMode() => setState(() {
    _mobileMode = _isLogin ? _AuthMode.signup : _AuthMode.login;
    _emailForm = false;
    _notice = null;
  });

  void _submit() {
    if (_isLoading) return;
    // What is missing is said on the field itself.
    if (!(_form.currentState?.validate() ?? false)) {
      setState(() => _notice = null);
      return;
    }
    _isLogin ? _handleEmailLogin() : _handleEmailSignup();
  }

  // The same checks the two handlers make. Signing in asks only that
  // something was typed: the backend judges the rest.
  String? _emailError(String? value) {
    final v = value ?? '';
    if (_isLogin) {
      return _sanitizeAuthInput(v).isEmpty ? 'Enter your email.' : null;
    }
    if (v.trim().isEmpty) return 'Enter your email.';
    return _emailShape.hasMatch(v.trim())
        ? null
        : 'Enter a valid email address.';
  }

  String? _passwordError(String? value) {
    final v = value ?? '';
    if (_isLogin) {
      return _sanitizeAuthInput(v).isEmpty ? 'Enter your password.' : null;
    }
    if (v.trim().isEmpty) return 'Enter a password.';
    return v.trim().length < 6 ? 'Use at least 6 characters.' : null;
  }

  /// Google, Apple (Apple devices only) and phone (phones only). On the
  /// first sign-up screen Google is the one filled button.
  List<Widget> _socialButtons(bool busy, {required bool googleFirst}) => [
    CruButton(
      label: 'Continue with Google',
      kind: googleFirst ? CruButtonKind.primary : CruButtonKind.secondary,
      large: true,
      expand: true,
      onPressed: busy ? null : _handleGoogleSignIn,
    ),
    if (!kIsWeb && (Platform.isIOS || Platform.isMacOS)) ...[
      const SizedBox(height: CruSpace.s12),
      SizedBox(
        width: double.infinity,
        height: 44,
        child: SignInWithAppleButton(
          height: 44,
          borderRadius: const BorderRadius.all(
            Radius.circular(CruRadius.control),
          ),
          style: Theme.of(context).brightness == Brightness.dark
              ? SignInWithAppleButtonStyle.white
              : SignInWithAppleButtonStyle.black,
          onPressed: busy ? null : _handleAppleSignIn,
        ),
      ),
    ],
    if (_phoneSignInAvailable) ...[
      const SizedBox(height: CruSpace.s12),
      CruButton(
        label: 'Continue with phone number',
        icon: CruIcons.phone,
        kind: CruButtonKind.secondary,
        large: true,
        expand: true,
        onPressed: busy ? null : _handlePhoneSignIn,
      ),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // Blank while the first-launch flag loads, so the form doesn't open on
    // Sign in and then switch to Create account.
    if (_getStarted == null) return Scaffold(backgroundColor: c.canvas);
    final login = _isLogin;
    // On a phone the keyboard would cover the Google and phone buttons.
    final typeAtOnce = !cruIsPhone(context);
    final busy = _isLoading;
    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: CruSpace.s16,
              vertical: CruSpace.s32,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _kAuthMaxWidth),
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _AppMark(),
                    const SizedBox(height: CruSpace.s32),
                    if (!login) ...[
                      const OnboardingProgress(step: 0),
                      const SizedBox(height: CruSpace.s24),
                    ],
                    Semantics(
                      header: true,
                      child: Text(
                        login ? 'Sign in' : 'Create your account',
                        style: CruType.largeTitle.tint(c.label),
                      ),
                    ),
                    const SizedBox(height: CruSpace.s6),
                    Text(
                      login
                          ? 'Welcome back to CruDoc.'
                          : 'Free for $kTrialDays days.',
                      style: CruType.lead.tint(c.label2),
                    ),
                    const SizedBox(height: CruSpace.s24),
                    if (login || _emailForm) ...[
                      CruCard(
                        child: Form(
                          key: _form,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Keyed, by mode where the rules differ, so
                              // switching starts the fields clean.
                              if (!login) ...[
                                CruTextField(
                                  key: const ValueKey('name'),
                                  label: 'Your name',
                                  controller: _nameController,
                                  autofocus: typeAtOnce,
                                  textCapitalization: TextCapitalization.words,
                                  textInputAction: TextInputAction.next,
                                  autofillHints: const [AutofillHints.name],
                                ),
                                const SizedBox(height: CruSpace.s16),
                              ],
                              CruTextField(
                                key: ValueKey('email-${_mobileMode.name}'),
                                label: 'Email',
                                controller: _emailController,
                                autofocus: typeAtOnce && login,
                                keyboardType: TextInputType.emailAddress,
                                autofillHints: const [AutofillHints.email],
                                textInputAction: TextInputAction.next,
                                // Past the Show link, to the password.
                                onSubmitted: (_) =>
                                    _passwordFocus.requestFocus(),
                                validator: _emailError,
                                showValid: !login,
                              ),
                              const SizedBox(height: CruSpace.s16),
                              CruTextField(
                                key: ValueKey('password-${_mobileMode.name}'),
                                label: 'Password',
                                controller: _passwordController,
                                focusNode: _passwordFocus,
                                obscureText: _obscurePassword,
                                keyboardType: TextInputType.visiblePassword,
                                autofillHints: [
                                  login
                                      ? AutofillHints.password
                                      : AutofillHints.newPassword,
                                ],
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) => _submit(),
                                validator: _passwordError,
                                showValid: !login,
                                trailing: CruLink(
                                  label: _obscurePassword ? 'Show' : 'Hide',
                                  onPressed: () => setState(
                                    () => _obscurePassword = !_obscurePassword,
                                  ),
                                ),
                              ),
                              if (login)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                      top: CruSpace.s8,
                                    ),
                                    child: CruLink(
                                      label: 'Forgot password?',
                                      onPressed: _handleForgotPassword,
                                    ),
                                  ),
                                ),
                              if (_notice != null) ...[
                                const SizedBox(height: CruSpace.s12),
                                Text(
                                  _notice!,
                                  style: CruType.text.tint(
                                    _noticeIsError ? c.label : c.greenText,
                                  ),
                                ),
                              ],
                              const SizedBox(height: CruSpace.s20),
                              CruButton(
                                label: busy
                                    ? 'Please wait…'
                                    : (login ? 'Sign in' : 'Create account'),
                                large: true,
                                expand: true,
                                onPressed: busy ? null : _submit,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: CruSpace.s20),
                      const _OrDivider(),
                      const SizedBox(height: CruSpace.s20),
                      ..._socialButtons(busy, googleFirst: false),
                    ] else ...[
                      ..._socialButtons(busy, googleFirst: true),
                      const SizedBox(height: CruSpace.s16),
                      Center(
                        child: CruLink(
                          label: 'Use email instead',
                          onPressed: busy
                              ? null
                              : () => setState(() => _emailForm = true),
                        ),
                      ),
                    ],
                    const SizedBox(height: CruSpace.s24),
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: CruSpace.s4,
                      children: [
                        Text(
                          login ? 'New to CruDoc?' : 'Already have an account?',
                          style: CruType.text.tint(c.label2),
                        ),
                        CruLink(
                          label: login ? 'Create an account' : 'Sign in',
                          onPressed: _switchMode,
                        ),
                      ],
                    ),
                    const SizedBox(height: CruSpace.s20),
                    const LegalLinksRow(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Content column width on wide screens.
const double _kAuthMaxWidth = 400;

enum _AuthMode { login, signup }

/// The app mark and wordmark, as in the sidebar.
class _AppMark extends StatelessWidget {
  const _AppMark();

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      label: 'CruDoc',
      excludeSemantics: true,
      child: Row(
        children: [
          Container(
            width: CruSize.appMark,
            height: CruSize.appMark,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: c.accent,
              shape: cruShape(CruRadius.appMark),
            ),
            child: CruIcon(
              CruIcons.plus,
              size: 16,
              strokeWidth: 3.4,
              color: c.onAccent,
            ),
          ),
          const SizedBox(width: CruSpace.s10),
          Text('CruDoc', style: CruType.wordmark.tint(c.label)),
        ],
      ),
    );
  }
}

/// A hairline either side of "or".
class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Row(
      children: [
        const Expanded(child: CruSeparator()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
          child: Text('or', style: CruType.caption.tint(c.label3)),
        ),
        const Expanded(child: CruSeparator()),
      ],
    );
  }
}
