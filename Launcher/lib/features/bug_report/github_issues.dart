// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 simonlinuxcraft

import 'package:dio/dio.dart';
import 'package:kyber_launcher/main.dart';

const _clientId = 'Iv23liDDG61eA6wAt5a8';
const _repo = 'simonlinuxcraft/kyber-linuxport-unofficial';

class DeviceCode {
  DeviceCode(Map<String, dynamic> json)
    : deviceCode = json['device_code'] as String,
      userCode = json['user_code'] as String,
      verificationUri = json['verification_uri'] as String,
      interval = json['interval'] as int? ?? 5,
      expiresAt = DateTime.now().add(
        Duration(seconds: json['expires_in'] as int? ?? 900),
      );

  final String deviceCode;
  final String userCode;
  final String verificationUri;
  final int interval;
  final DateTime expiresAt;
}

class GitHubException implements Exception {
  GitHubException(this.message);
  final String message;
  @override
  String toString() => message;
}

class GitHubSignedOut extends GitHubException {
  GitHubSignedOut() : super('Sign in to GitHub again.');
}

class GitHubIssues {
  static final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 30),
      validateStatus: (_) => true,
      headers: {'Accept': 'application/json'},
    ),
  );

  static bool get signedIn => box.get('githubToken') != null;

  static String? get login => box.get('githubLogin') as String?;

  static Future<DeviceCode> startLogin() async {
    final data = await _json(
      () => _dio.post<dynamic>(
        'https://github.com/login/device/code',
        queryParameters: {'client_id': _clientId},
      ),
    );
    if (data['device_code'] == null) {
      throw GitHubException('GitHub did not hand out a sign-in code.');
    }
    return DeviceCode(data);
  }

  static Future<bool> waitForLogin(
    DeviceCode code,
    bool Function() cancelled,
  ) async {
    var interval = code.interval;
    var failures = 0;
    while (!cancelled()) {
      if (DateTime.now().isAfter(code.expiresAt)) {
        throw GitHubException('The code expired. Request a new one.');
      }
      await Future<void>.delayed(Duration(seconds: interval));
      if (cancelled()) break;
      final Map<String, dynamic> data;
      try {
        data = await _token({
          'device_code': code.deviceCode,
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
        });
        failures = 0;
      } on GitHubException {
        if (++failures >= 5) rethrow;
        continue;
      }
      switch (data['error']) {
        case null:
          if (cancelled()) return false;
          await _store(data);
          return true;
        case 'authorization_pending':
          continue;
        case 'slow_down':
          interval = data['interval'] as int? ?? interval + 5;
        case 'access_denied':
          throw GitHubException('Sign-in was declined on GitHub.');
        case 'expired_token':
          throw GitHubException('The code expired. Request a new one.');
        default:
          throw GitHubException(
            'GitHub sign-in failed: '
            '${data['error_description'] ?? data['error']}',
          );
      }
    }
    return false;
  }

  static Future<void> signOut() => box.deleteAll(
    ['githubToken', 'githubRefresh', 'githubExpiry', 'githubLogin'],
  );

  static Future<String> createIssue(String title, String body) async {
    final token = await _validToken();
    if (token == null) throw GitHubSignedOut();
    final Response<dynamic> r;
    try {
      r = await _dio.post<dynamic>(
        'https://api.github.com/repos/$_repo/issues',
        data: {'title': title, 'body': body},
        options: Options(headers: _api(token)),
      );
    } on DioException {
      throw GitHubException('GitHub could not be reached. Try again.');
    }
    final data = r.data is Map<String, dynamic>
        ? r.data as Map<String, dynamic>
        : const <String, dynamic>{};
    if (r.statusCode == 201 && data['html_url'] is String) {
      return data['html_url'] as String;
    }
    if (r.statusCode == 401) {
      await signOut();
      throw GitHubSignedOut();
    }
    throw GitHubException(
      'GitHub refused the report (${r.statusCode}): '
      '${data['message'] ?? ''}',
    );
  }

  static Map<String, String> _api(String token) => {
    'Authorization': 'Bearer $token',
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
  };

  static Future<Map<String, dynamic>> _json(
    Future<Response<dynamic>> Function() request,
  ) async {
    try {
      final data = (await request()).data;
      if (data is Map<String, dynamic>) return data;
    } on DioException {
      throw GitHubException('GitHub could not be reached. Try again.');
    }
    throw GitHubException('GitHub sent an unexpected answer. Try again.');
  }

  static Future<Map<String, dynamic>> _token(Map<String, String> params) =>
      _json(
        () => _dio.post<dynamic>(
          'https://github.com/login/oauth/access_token',
          queryParameters: {'client_id': _clientId, ...params},
        ),
      );

  static Future<void> _store(Map<String, dynamic> data) async {
    final token = data['access_token'] as String;
    await box.putAll({
      'githubToken': token,
      'githubRefresh': data['refresh_token'],
      'githubExpiry': DateTime.now()
          .add(Duration(seconds: data['expires_in'] as int? ?? 28800))
          .millisecondsSinceEpoch,
    });
    try {
      final user = await _dio.get<dynamic>(
        'https://api.github.com/user',
        options: Options(headers: _api(token)),
      );
      final name = user.data is Map ? (user.data as Map)['login'] : null;
      if (name is String) await box.put('githubLogin', name);
    } on DioException {
      return;
    }
  }

  static Future<String?> _validToken() async {
    final token = box.get('githubToken') as String?;
    final expiry = box.get('githubExpiry') as int?;
    if (token == null) return null;
    final soon = DateTime.now().add(const Duration(minutes: 5));
    if (expiry == null || soon.millisecondsSinceEpoch < expiry) return token;

    final refresh = box.get('githubRefresh') as String?;
    if (refresh == null) {
      await signOut();
      return null;
    }
    final data = await _token({
      'grant_type': 'refresh_token',
      'refresh_token': refresh,
    });
    if (data['access_token'] is String) {
      await _store(data);
      return data['access_token'] as String;
    }
    if (data['error'] == 'bad_refresh_token' ||
        data['error'] == 'unauthorized_client') {
      await signOut();
      return null;
    }
    throw GitHubException(
      'GitHub could not renew the sign-in: '
      '${data['error_description'] ?? data['error'] ?? 'no answer'}',
    );
  }
}
