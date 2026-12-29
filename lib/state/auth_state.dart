// Who is signed in. The server address and session token live in the device's secure storage
// (Keychain on iOS, Keystore on Android, Credential Manager on Windows, libsecret on Linux).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/api_client.dart';

enum AuthStatus { loading, signedOut, signedIn }

class AuthState extends ChangeNotifier {
  static const _storage = FlutterSecureStorage();

  AuthStatus status = AuthStatus.loading;
  String serverUrl = '';
  String username = '';
  bool isAdmin = false;
  String? _token;

  /// Client for the signed-in user. Null while signed out.
  ApiClient? client;

  /// Called once at start-up: restore a saved login if there is one.
  Future<void> init() async {
    try {
      // A timeout so a stuck keychain read can never leave the app on the loading spinner.
      serverUrl = await _storage.read(key: 'serverUrl').timeout(const Duration(seconds: 10)) ?? '';
      _token = await _storage.read(key: 'token').timeout(const Duration(seconds: 10));
      username = await _storage.read(key: 'username').timeout(const Duration(seconds: 10)) ?? '';
      isAdmin = (await _storage.read(key: 'isAdmin').timeout(const Duration(seconds: 10))) == '1';
    } catch (_) {
      // Secure storage can fail on a locked-down Linux desktop: start signed out.
      _token = null;
    }
    if (_token != null && serverUrl.isNotEmpty) {
      client = _makeClient(serverUrl, _token);
      status = AuthStatus.signedIn;
    } else {
      status = AuthStatus.signedOut;
    }
    notifyListeners();
  }

  // The client reports 401 here, which means the session expired or was ended.
  ApiClient _makeClient(String url, String? token) =>
      ApiClient(url, token: token, onUnauthorized: signOut);

  String get _device => '${Platform.operatingSystem} app';

  /// Log in with a username and password. Throws ApiException with a readable message.
  Future<void> signIn(String server, String user, String password) async {
    final url = ApiClient.normalizeUrl(server);
    final data = await ApiClient(url).login(user.trim(), password, _device);
    await _save(url, data);
  }

  /// Create an account with an invite code (the very first account uses the server's bootstrap code).
  Future<void> signUp(
    String server,
    String user,
    String password,
    String inviteCode,
  ) async {
    final url = ApiClient.normalizeUrl(server);
    final data = await ApiClient(
      url,
    ).signup(user.trim(), password, inviteCode.trim(), _device);
    await _save(url, data);
  }

  Future<void> _save(String url, Map<String, dynamic> data) async {
    final u = data['user'] as Map<String, dynamic>;
    serverUrl = url;
    _token = data['token'] as String;
    username = u['username'] as String;
    isAdmin = u['isAdmin'] == true;
    try {
      await _storage.write(key: 'serverUrl', value: serverUrl);
      await _storage.write(key: 'token', value: _token);
      await _storage.write(key: 'username', value: username);
      await _storage.write(key: 'isAdmin', value: isAdmin ? '1' : '0');
    } catch (_) {
      // Could not persist: the user stays signed in until the app closes.
    }
    client = _makeClient(serverUrl, _token);
    status = AuthStatus.signedIn;
    notifyListeners();
  }

  /// Change the password. The server signs out every other device and returns a new token,
  /// so this device stays signed in. Throws ApiException with a readable message.
  Future<void> changePassword(String current, String next) async {
    final c = client;
    if (c == null) return;
    final fresh = await c.changePassword(current, next, _device);
    _token = fresh;
    client = _makeClient(
      serverUrl,
      _token,
    ); // the old client still holds the dead token
    try {
      await _storage.write(key: 'token', value: _token);
    } catch (_) {}
    notifyListeners();
  }

  /// The account's data as JSON text, for saving to a file. Throws ApiException (wrong password, offline...).
  Future<String> exportAccount(String password) async {
    final c = client;
    if (c == null) throw ApiException('Not signed in', status: 401);
    final data = await c.exportAccount(password);
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  /// Deletes the account on the server, then forgets everything on this device (downloaded files stay).
  Future<void> deleteAccount(String password) async {
    final c = client;
    if (c == null) throw ApiException('Not signed in', status: 401);
    await c.deleteAccount(password); // throws when the password is wrong
    status = AuthStatus.signedOut; // the session died with the account: nothing to log out of
    client = null;
    _token = null;
    isAdmin = false;
    notifyListeners();
    try {
      await _storage.delete(key: 'token');
      await _storage.delete(key: 'isAdmin');
    } catch (_) {}
  }

  /// End the session on the server (best effort) and forget it on this device.
  Future<void> signOut() async {
    if (status == AuthStatus.signedOut)
      return; // already done, e.g. two 401s in a row
    final old = client;
    status = AuthStatus.signedOut; // flip first so repeated calls do nothing
    client = null;
    _token = null;
    isAdmin = false;
    notifyListeners();
    await old?.logout();
    try {
      await _storage.delete(key: 'token');
      await _storage.delete(key: 'isAdmin');
    } catch (_) {}
  }
}
