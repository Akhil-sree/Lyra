import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../config.dart';
import 'settings_store.dart';

/// What Lyra can actually see. There is no Lyra server, so this describes the
/// two things the phone really depends on: a network path, and OpenRouter
/// answering on it.
enum NetStatus {
  /// No OpenRouter key stored yet.
  notConfigured,

  /// The phone reached OpenRouter.
  online,

  /// Network up, OpenRouter answered but is unhealthy.
  providerDown,

  /// No usable network interface (DNS/connect failure).
  offline,
}

/// One cheap request to OpenRouter's public model list per manual refresh —
/// no key, no quota, no inference. Never polled on a timer; the call screen
/// probes on open, on start, on retry and when the user taps the label.
///
/// Concurrent callers share one request: the label is tap-to-refresh, and a
/// status check that raced itself used to be able to issue duplicates.
class NetworkStatusService {
  final http.Client _client;
  Future<NetStatus>? _inFlight;
  NetworkStatusService({http.Client? client}) : _client = client ?? http.Client();

  Future<NetStatus> probe(ApiConfig config) {
    final pending = _inFlight;
    if (pending != null) return pending;
    if (!config.isConfigured) return Future.value(NetStatus.notConfigured);
    final fut = _probe(config).whenComplete(() => _inFlight = null);
    _inFlight = fut;
    return fut;
  }

  Future<NetStatus> _probe(ApiConfig config) async {
    try {
      final res = await _client
          .get(Uri.parse('${LyraConfig.openrouterBaseUrl}/models'))
          .timeout(const Duration(seconds: 8));
      // Any HTTP answer proves the route works. 401 here would mean the models
      // list became authenticated; that is still a reachable provider.
      if (res.statusCode < 500) return NetStatus.online;
      return NetStatus.providerDown;
    } on TimeoutException {
      return NetStatus.offline;
    } on SocketException {
      return NetStatus.offline;
    } on TlsException {
      return NetStatus.offline; // e.g. a Wi-Fi sign-in page
    } on http.ClientException {
      return NetStatus.offline;
    } catch (_) {
      return NetStatus.providerDown;
    }
  }

  void dispose() {
    _inFlight = null;
    _client.close();
  }
}