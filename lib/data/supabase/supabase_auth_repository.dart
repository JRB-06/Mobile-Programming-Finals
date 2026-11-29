import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_exception.dart';
import '../../models/app_user.dart';
import '../local/local_db.dart';
import '../repositories.dart';

/// Deep link the OAuth, confirmation and reset emails return to. Must match
/// the intent-filter in AndroidManifest.xml and the Supabase redirect URLs.
const authCallbackUrl = 'com.lospolloshermanos.app://login-callback';

class SupabaseAuthRepository implements AuthRepository {
  SupabaseAuthRepository(this.client, this.localDb) {
    _sessionUid = _auth.currentUser?.id;
    _sessionSub = _auth.onAuthStateChange.listen(
      (_) => _onSessionChange(),
      onError: (Object _) {},
    );
  }

  final SupabaseClient client;
  final LocalDb localDb;

  late final StreamSubscription<AuthState> _sessionSub;
  String? _sessionUid;

  GoTrueClient get _auth => client.auth;

  Future<void> dispose() async => _sessionSub.cancel();

  /// Local data belongs to one user: wipe it when the session ends or the
  /// user changes. Signing in from no session keeps what a guest had.
  void _onSessionChange() {
    final now = _auth.currentUser?.id;
    if (now == _sessionUid) return;
    final hadUser = _sessionUid != null;
    _sessionUid = now;
    if (hadUser) localDb.clearAll().catchError((Object _) {});
  }

  @override
  Stream<AppUser?> watchUser() {
    late final StreamController<AppUser?> out;
    StreamSubscription<AuthState>? authSub;
    StreamSubscription<List<Map<String, dynamic>>>? rowSub;
    String? uid;
    var hasLast = false;
    AppUser? last;

    void emit(AppUser? u) {
      if (hasLast && u == last) return;
      hasLast = true;
      last = u;
      out.add(u);
    }

    void fail(Object e, StackTrace s) {
      // After an error the next good value must emit even if it equals the last.
      hasLast = false;
      out.addError(_map(e), s);
    }

    void attach() {
      final user = _auth.currentUser;
      final previous = uid;
      uid = user?.id;
      rowSub?.cancel();
      rowSub = null;
      if (user == null) return emit(null);
      // A to B: drop A before B's profile loads, so nobody sees A's role.
      if (previous != null) emit(null);
      rowSub = client
          .from('profiles')
          .stream(primaryKey: ['id'])
          .eq('id', user.id)
          .listen((rows) {
            try {
              if (rows.isNotEmpty) emit(_toUser(rows.first, user));
            } catch (e, s) {
              fail(e, s);
            }
          }, onError: fail);
    }

    out = StreamController<AppUser?>(
      onListen: () {
        attach();
        authSub = _auth.onAuthStateChange.listen((_) {
          if (_auth.currentUser?.id != uid) attach();
        },
            // A failed background refresh must not replace a user already shown.
            onError: (Object e, StackTrace s) {
              if (last == null) fail(e, s);
            });
      },
      onCancel: () async {
        await authSub?.cancel();
        await rowSub?.cancel();
      },
    );
    return out.stream;
  }

  AppUser _toUser(Map<String, dynamic> row, User user) => AppUser(
    id: user.id,
    email: user.email ?? '',
    fullName: row['full_name'] as String? ?? '',
    phone: row['phone'] as String?,
    avatarUrl: row['avatar_url'] as String?,
    role: UserRole.fromDb(row['role'] as String),
    isBanned: row['is_banned'] as bool? ?? false,
  );

  @override
  Future<void> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async {
    _checkPassword(password);
    await _guard(() async {
      final res = await _auth.signUp(
        email: _key(email),
        password: password,
        data: {'full_name': fullName.trim()},
        emailRedirectTo: authCallbackUrl,
      );
      // Supabase hides a duplicate email behind an empty identities list.
      if (res.user?.identities?.isEmpty ?? false) {
        throw const EmailInUseException();
      }
    });
  }

  @override
  Future<void> signIn(String email, String password) => _guard(
    () => _auth.signInWithPassword(email: _key(email), password: password),
  );

  @override
  Future<void> signInWithGoogle() => _guard(() async {
    final launched = await _auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: authCallbackUrl,
      authScreenLaunchMode: LaunchMode.externalApplication,
    );
    if (!launched) throw const UnknownException('Could not open the browser.');
  });

  @override
  Future<void> resendConfirmation(String email) => _guard(
    () => _auth.resend(
      type: OtpType.signup,
      email: _key(email),
      emailRedirectTo: authCallbackUrl,
    ),
  );

  @override
  Future<void> sendPasswordReset(String email) => _guard(
    () => _auth.resetPasswordForEmail(_key(email), redirectTo: authCallbackUrl),
  );

  @override
  Future<void> updatePassword(String newPassword) async {
    _checkPassword(newPassword);
    await _guard(() => _auth.updateUser(UserAttributes(password: newPassword)));
  }

  @override
  Future<void> signOut() async {
    try {
      await _guard(() => _auth.signOut());
    } on AppException {
      // The local session is dropped before the server call, so a server
      // failure only means the server-side token was not revoked.
      if (_auth.currentSession != null) rethrow;
    } finally {
      // Also done by _onSessionChange, but that is async and may not have run yet.
      await localDb.clearAll();
    }
  }

  String _key(String email) => email.trim().toLowerCase();

  void _checkPassword(String p) {
    if (p.length < 8 || !p.contains(RegExp(r'\d'))) {
      throw const WeakPasswordException();
    }
  }

  Future<void> _guard(Future<void> Function() body) async {
    try {
      await body();
    } catch (e) {
      throw _map(e);
    }
  }

  /// The one place Supabase and network errors become [AppException]s.
  AppException _map(Object e) => switch (e) {
    AppException() => e,
    // No status code means the request never got an HTTP answer.
    AuthRetryableFetchException(statusCode: null) => const OfflineException(),
    AuthException() => switch (e.code) {
      'invalid_credentials' => const InvalidCredentialsException(),
      'email_not_confirmed' => const EmailNotConfirmedException(),
      'user_already_exists' || 'email_exists' => const EmailInUseException(),
      'weak_password' => const WeakPasswordException(),
      'same_password' => const ValidationException(
        'password',
        'Choose a password you haven\'t used before.',
      ),
      _ => UnknownException(e),
    },
    SocketException() => const OfflineException(),
    // shortcut: PostgREST/realtime wrap socket failures in http's ClientException, matched by text to avoid a direct http dependency.
    _ when e.toString().contains('SocketException') => const OfflineException(),
    _ => UnknownException(e),
  };
}
