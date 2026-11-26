/// Z-Library API client (Dart port).
///
/// The public surface (`Book` / `User` / `ApiResponse` / `ZLibraryApi` /
/// `DownloadLimitReachedException`) mirrors the private `olib-api-plugin`
/// package that the upstream Olib app depends on.
///
/// The HTTP layer is ported from the same author's public zlib-mcp client
/// (MIT, https://github.com/shiyi-0x7f/zlib-mcp), which documents the
/// verified upstream contract:
///   - POST /eapi/user/login        (form: email, password)
///   - POST /eapi/book/search       (form: message, languages[], extensions[], ...)
///   - GET  /eapi/book/{id}/{hash}/file  → {file: {downloadLink}}
///   - GET  /eapi/user/profile      → {user: {downloads_today, downloads_limit, ...}}
///
/// Endpoints marked "best effort" below follow the common eapi conventions
/// and degrade to `success: false` instead of crashing when upstream changes.
library;

import 'dart:convert';

import 'package:dio/dio.dart';

import 'models.dart';

const _notImplemented = 'not_implemented';

/// Thrown when the signed-in account has no downloads left for today.
class DownloadLimitReachedException implements Exception {
  const DownloadLimitReachedException();

  @override
  String toString() => 'DownloadLimitReachedException';
}

/// Upstream answered with an anti-bot redirect or a non-JSON (HTML) body.
/// Surfaced to the app as `ApiResponse.error == 'cf_blocked'`.
class _UpstreamBlocked implements Exception {
  const _UpstreamBlocked(this.detail);
  final String detail;
}

/// Upstream answered JSON with success != 1 (or an auth-level HTTP status).
class _ApiFailure implements Exception {
  const _ApiFailure(this.error);
  final String error;
}

/// Quota-exhaustion text hidden inside free-form upstream messages.
final _quotaPattern = RegExp(
  r'daily limit|download limit|limit (is )?(reached|exceeded)|too many downloads',
  caseSensitive: false,
);

/// Browser UA — without it the anti-bot layer rejects requests outright.
const _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/110.0.0.0 Safari/537.36';

const _defaultDomain = 'bookroom.lifestyle';

/// Z-Library API client.
class ZLibraryApi {
  ZLibraryApi({String domain = _defaultDomain})
      : _domain = _normalizeDomain(domain) {
    _dio = Dio(
      BaseOptions(
        baseUrl: 'https://$_domain',
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 60),
        // The anti-bot layer (DiamWall) answers with 30x self-redirects;
        // following them would hide that signal, so handle 3xx manually.
        followRedirects: false,
        validateStatus: (status) => status != null && status < 400,
        headers: {
          'accept': 'application/json, text/plain, */*',
          'accept-language': 'en-US,en;q=0.9',
          'user-agent': _userAgent,
        },
      ),
    );
  }

  late final Dio _dio;
  String _domain;
  String? _remixUserId;
  String? _remixUserKey;

  /// Whether the client currently holds remix credentials.
  bool get isLoggedIn => _remixUserId != null && _remixUserKey != null;

  // ── Session / domain ────────────────────────────────────────────

  /// Switch the mirror/domain used for subsequent requests.
  void setDomain(String domain) {
    final next = _normalizeDomain(domain);
    if (next == _domain) return;
    _domain = next;
    _dio.options.baseUrl = 'https://$_domain';
  }

  static String _normalizeDomain(String input) {
    var d = input.trim();
    d = d.replaceFirst(RegExp(r'^https?://'), '');
    d = d.split('/').first;
    return d.isEmpty ? _defaultDomain : d;
  }

  // ── Account ──────────────────────────────────────────────────────

  /// Email + password → remix credentials (cookie-based session).
  Future<ApiResponse<User>> login(String email, String password) async {
    try {
      final payload = await _request(
        'POST',
        '/eapi/user/login',
        form: _form({'email': email, 'password': password}),
        allowNonOk: true, // upstream replies HTTP 400 with a JSON body
      );
      final map = _asMap(payload);
      if (!_isOk(map)) {
        return ApiResponse<User>(
          success: false,
          error: _str(map['error']) ?? 'login rejected by upstream',
        );
      }
      final user = _asMap(map['user']);
      final id = _str(user['id']) ?? _str(user['remix_userid']);
      final key = _str(user['remix_userkey']);
      if (id == null || key == null) {
        return const ApiResponse<User>(
          success: false,
          error: 'login response carried no remix credentials',
        );
      }
      _remixUserId = id;
      _remixUserKey = key;

      // The login payload carries no quota info; refresh it from profile.
      final profile = await getProfile();
      if (profile.success && profile.data != null) {
        return profile;
      }
      return ApiResponse<User>(
        success: true,
        data: User(
          id: id,
          name: _str(user['name']) ?? '',
          email: _str(user['email']) ?? email,
          remixUserkey: key,
        ),
      );
    } on _UpstreamBlocked catch (e) {
      return ApiResponse<User>(success: false, error: 'cf_blocked (${e.detail})');
    } on _ApiFailure catch (e) {
      return ApiResponse<User>(success: false, error: e.error);
    }
  }

  /// Re-establish a session from stored remix credentials.
  Future<ApiResponse<User>> loginWithToken(
    String userId,
    String userKey,
  ) async {
    _remixUserId = userId;
    _remixUserKey = userKey;
    try {
      final payload = await _request('GET', '/eapi/user/profile');
      final user = _userFromProfile(payload);
      if (user == null) {
        return const ApiResponse<User>(
          success: false,
          error: 'profile response carried no user',
        );
      }
      return ApiResponse<User>(success: true, data: user);
    } on _UpstreamBlocked catch (e) {
      return ApiResponse<User>(success: false, error: 'cf_blocked (${e.detail})');
    } on _ApiFailure catch (e) {
      return ApiResponse<User>(success: false, error: e.error);
    }
  }

  /// Registration flow — disabled in the app upstream ("API 不支持").
  Future<ApiResponse<void>> sendCode(
    String email,
    String password,
    String name,
  ) async => const ApiResponse<void>(success: false, error: _notImplemented);

  Future<ApiResponse<User>> verifyCode(
    String email,
    String password,
    String name,
    String code,
  ) async => const ApiResponse<User>(success: false, error: _notImplemented);

  /// GET /eapi/user/profile → user with downloadsLeft = limit - today.
  Future<ApiResponse<User>> getProfile() async {
    try {
      final payload = await _request('GET', '/eapi/user/profile');
      final user = _userFromProfile(payload);
      if (user == null) {
        return const ApiResponse<User>(
          success: false,
          error: 'profile response carried no user',
        );
      }
      return ApiResponse<User>(success: true, data: user);
    } on _UpstreamBlocked catch (e) {
      return ApiResponse<User>(success: false, error: 'cf_blocked (${e.detail})');
    } on _ApiFailure catch (e) {
      return ApiResponse<User>(success: false, error: e.error);
    }
  }

  // ── Book lists ───────────────────────────────────────────────────

  /// GET /eapi/book/{id}/{hash} — book detail (best-effort shape).
  Future<ApiResponse<Book>> getBookInfo(String bookId, String? hashId) async {
    try {
      final payload = await _request('GET', '/eapi/book/$bookId/$hashId');
      final map = _asMap(payload);
      final rawBook = map['book'] ?? map;
      final book = _bookFrom(rawBook);
      if (book == null) {
        return const ApiResponse<Book>(success: false, error: 'bad book payload');
      }
      return ApiResponse<Book>(success: true, data: book);
    } on _UpstreamBlocked catch (e) {
      return ApiResponse<Book>(success: false, error: 'cf_blocked (${e.detail})');
    } on _ApiFailure catch (e) {
      return ApiResponse<Book>(success: false, error: e.error);
    }
  }

  /// GET /eapi/book/mostpopular (best-effort shape).
  Future<ApiResponse<List<Book>>> getMostPopular() => _bookList(
        () => _request('GET', '/eapi/book/mostpopular'),
      );

  /// GET /eapi/user/recommended (best-effort; empty on failure).
  Future<ApiResponse<List<Book>>> getUserRecommended() async {
    final result = await _bookList(
      () => _request('GET', '/eapi/user/recommended'),
    );
    if (!result.success) {
      return const ApiResponse<List<Book>>(success: true, data: []);
    }
    return result;
  }

  /// GET /eapi/book/recent (best-effort shape).
  Future<ApiResponse<List<Book>>> getRecently() => _bookList(
        () => _request('GET', '/eapi/book/recent'),
      );

  /// GET /eapi/book/{id}/{hash}/similar (best-effort shape).
  Future<ApiResponse<List<Book>>> similar(String bookId, String hashId) =>
      _bookList(() => _request('GET', '/eapi/book/$bookId/$hashId/similar'));

  /// POST /eapi/book/search — message, languages[], extensions[], order, page, limit.
  Future<ApiResponse<List<Book>>> search({
    String message = '',
    List<String>? languages,
    List<String>? extensions,
    String? order,
    int page = 1,
    int limit = 20,
  }) async {
    try {
      final payload = await _request(
        'POST',
        '/eapi/book/search',
        form: _form({
          'message': message,
          'languages[]': languages,
          'extensions[]': extensions,
          'order': order,
          'page': page,
          'limit': limit,
        }),
      );
      return _parseBookPage(payload);
    } on _UpstreamBlocked catch (e) {
      return ApiResponse<List<Book>>(success: false, error: 'cf_blocked (${e.detail})');
    } on _ApiFailure catch (e) {
      return ApiResponse<List<Book>>(success: false, error: e.error);
    }
  }

  /// Reader comments, returned raw for the app model to parse
  /// (source: GET /papi/comments/book/{id}/{offset}).
  Future<Map<String, dynamic>> getBookComments(String bookId) async {
    try {
      final payload = await _request('GET', '/papi/comments/book/$bookId/0');
      return Map<String, dynamic>.from(_asMap(payload));
    } on _UpstreamBlocked catch (e) {
      return {'success': false, 'error': 'cf_blocked (${e.detail})'};
    } on _ApiFailure catch (e) {
      return {'success': false, 'error': e.error};
    }
  }

  // ── Shelf ────────────────────────────────────────────────────────

  /// POST /eapi/user/saved — paginated saved list (best-effort shape).
  Future<ApiResponse<List<Book>>> getUserSaved({
    int page = 1,
    int limit = 50,
  }) => _bookList(
        () => _request(
          'POST',
          '/eapi/user/saved',
          form: _form({'page': page, 'limit': limit}),
        ),
      );

  /// POST /eapi/user/downloads — paginated download history.
  Future<ApiResponse<List<Book>>> getUserDownloaded({int limit = 50}) =>
      _bookList(
        () => _request(
          'POST',
          '/eapi/user/downloads',
          form: _form({'page': 1, 'limit': limit}),
        ),
      );

  /// POST /eapi/book/{id}/add (best-effort shape).
  Future<ApiResponse<void>> saveBook(String bookId) async {
    try {
      final payload = await _request(
        'POST',
        '/eapi/book/$bookId/add',
        form: _form({'id': bookId}),
      );
      return ApiResponse<void>(success: _isOk(_asMap(payload)));
    } on _UpstreamBlocked catch (e) {
      return ApiResponse<void>(success: false, error: 'cf_blocked (${e.detail})');
    } on _ApiFailure catch (e) {
      return ApiResponse<void>(success: false, error: e.error);
    }
  }

  /// POST /eapi/book/{id}/delete (best-effort shape).
  Future<ApiResponse<void>> unsaveUserBook(String bookId) async {
    try {
      final payload = await _request(
        'POST',
        '/eapi/book/$bookId/delete',
        form: _form({'id': bookId}),
      );
      return ApiResponse<void>(success: _isOk(_asMap(payload)));
    } on _UpstreamBlocked catch (e) {
      return ApiResponse<void>(success: false, error: 'cf_blocked (${e.detail})');
    } on _ApiFailure catch (e) {
      return ApiResponse<void>(success: false, error: e.error);
    }
  }

  // ── Download ─────────────────────────────────────────────────────

  /// Resolve the download link, then stream the file to [savePath].
  ///
  /// Throws [DownloadLimitReachedException] when the quota is exhausted;
  /// DioExceptions (network, cancelled) propagate to the caller.
  Future<void> downloadBook(
    String bookId,
    String hash,
    String savePath, {
    ProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    dynamic payload;
    try {
      payload = await _request('GET', '/eapi/book/$bookId/$hash/file');
    } on _ApiFailure catch (e) {
      if (_quotaPattern.hasMatch(e.error)) {
        throw const DownloadLimitReachedException();
      }
      rethrow;
    }
    final map = _asMap(payload);
    final file = _asMap(map['file']);
    final link = _str(file['downloadLink']);
    if (link == null) {
      // Quota exhaustion arrives as free text instead of a downloadLink.
      final note = _str(map['message']) ?? _str(file['description']) ?? '';
      if (_quotaPattern.hasMatch(note)) {
        throw const DownloadLimitReachedException();
      }
      throw StateError(note.isEmpty ? 'response carried no downloadLink' : note);
    }
    await _dio.download(
      link,
      savePath,
      options: Options(
        headers: {..._authCookie, 'user-agent': _userAgent},
        followRedirects: true,
      ),
      onReceiveProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  // ── Internals ────────────────────────────────────────────────────

  Map<String, String> get _authCookie {
    if (!isLoggedIn) return const {};
    return {
      'cookie':
          'siteLanguageV2=en; remix_userid=$_remixUserId; remix_userkey=$_remixUserKey',
    };
  }

  Future<dynamic> _request(
    String method,
    String path, {
    String? form,
    bool allowNonOk = false,
  }) async {
    Response<String> response;
    try {
      response = await _dio.request<String>(
        path,
        data: form,
        options: Options(
          method: method,
          responseType: ResponseType.plain,
          headers: {
            ..._authCookie,
            if (form != null)
              'content-type': 'application/x-www-form-urlencoded; charset=UTF-8',
          },
          validateStatus:
              allowNonOk ? (status) => status != null && status < 500 : null,
        ),
      );
    } on DioException catch (e) {
      final failed = e.response;
      // No HTTP response at all → genuine network failure; let callers treat
      // it as transient (the app keeps cached credentials on these).
      if (failed == null) rethrow;
      throw _failureFromHttp(failed);
    }

    final status = response.statusCode ?? 0;

    // DiamWall-style self-redirects mean the anti-bot layer took over.
    if (status >= 300 && status < 400) {
      throw _UpstreamBlocked('HTTP $status redirect');
    }

    final body = response.data ?? '';
    dynamic json;
    try {
      json = jsonDecode(body);
    } on FormatException {
      // HTML challenge page or an upstream layout change.
      throw _UpstreamBlocked('non-JSON body (HTTP $status)');
    }

    // HTTP 200 + {success: 0, error: "..."} is the normal failure shape.
    if (json is Map) {
      final success = json['success'];
      if (success == 0 || success == false) {
        final detail =
            _str(json['error']) ?? _str(json['message']) ?? 'request rejected';
        throw _ApiFailure(detail);
      }
    }
    return json;
  }

  /// Convert an HTTP error response into the app's error vocabulary, keeping
  /// the upstream `{"success":0,"error":"..."}` detail when present.
  _ApiFailure _failureFromHttp(Response<dynamic> response) {
    final status = response.statusCode ?? 0;
    if (status >= 300 && status < 400) {
      throw _UpstreamBlocked('HTTP $status redirect');
    }
    final body = response.data;
    if (body is Map) {
      final detail = _str(body['error']) ?? _str(body['message']);
      if (detail != null) return _ApiFailure(detail);
    }
    final text = body is String ? body : '';
    try {
      final json = jsonDecode(text);
      if (json is Map) {
        final detail = _str(json['error']) ?? _str(json['message']);
        if (detail != null) return _ApiFailure(detail);
      }
    } on FormatException {
      // fall through to status-based messages
    }
    if (status == 401 || status == 403) {
      return _ApiFailure('unauthorized (HTTP $status)');
    }
    if (status == 429) {
      return const _ApiFailure('too many requests (HTTP 429)');
    }
    return _ApiFailure('upstream replied HTTP $status');
  }

  Future<ApiResponse<List<Book>>> _bookList(
    Future<dynamic> Function() fetch,
  ) async {
    try {
      return _parseBookPage(await fetch());
    } on _UpstreamBlocked catch (e) {
      return ApiResponse<List<Book>>(success: false, error: 'cf_blocked (${e.detail})');
    } on _ApiFailure catch (e) {
      return ApiResponse<List<Book>>(success: false, error: e.error);
    }
  }

  ApiResponse<List<Book>> _parseBookPage(dynamic payload) {
    final map = _asMap(payload);
    final rawBooks = map['books'] ?? map['items'] ?? const [];
    final books = [
      if (rawBooks is List) ...rawBooks.map(_bookFrom).whereType<Book>(),
    ];
    final pagination = _asMap(map['pagination']);
    final totalPages = _toInt(pagination['total_pages']);
    final totalItems = _toInt(pagination['total_items']);
    return ApiResponse<List<Book>>(
      success: true,
      data: books,
      meta: <String, dynamic>{
        if (totalPages != null) 'total_pages': totalPages,
        if (totalItems != null) 'total_items': totalItems,
      },
    );
  }

  User? _userFromProfile(dynamic payload) {
    final map = _asMap(payload);
    if (!_isOk(map)) return null;
    final user = _asMap(map['user']);
    if (user.isEmpty) return null;
    final id = _str(user['id']) ?? _str(user['remix_userid']);
    if (id == null) return null;
    final today = _toInt(user['downloads_today']) ?? 0;
    final limit = _toInt(user['downloads_limit']) ?? 0;
    return User(
      id: id,
      name: _str(user['name']) ?? '',
      email: _str(user['email']) ?? '',
      remixUserkey: _remixUserKey ?? '',
      downloadsLeft: limit >= today ? limit - today : 0,
    );
  }

  Book? _bookFrom(dynamic raw) {
    if (raw is! Map) return null;
    final id = _toInt(raw['id']);
    if (id == null) return null;
    return Book(
      id: id,
      title: _str(raw['title']) ?? '',
      author: _str(raw['author']),
      cover: _str(raw['cover']) ?? _str(raw['coverUrl']),
      extension: _str(raw['extension']),
      hash: _str(raw['hash']),
      year: _toInt(raw['year']),
      interestScore: _str(raw['interestScore']),
      filesizeString:
          _str(raw['filesizeString']) ?? _str(raw['filesize_human']),
      description: _str(raw['description']) ?? _str(raw['annotation']),
      publisher: _str(raw['publisher']),
      pages: _toInt(raw['pages']) ?? _toInt(raw['pagesCount']),
      language: _str(raw['language']),
      series: _str(raw['series']) ?? _str(raw['seriesAll']),
      readOnlineUrl: _str(raw['readUrl']) ?? _str(raw['readOnlineUrl']),
    );
  }

  /// Treat an absent `success` field as OK; only explicit 0/false fail.
  static bool _isOk(Map map) {
    final success = map['success'];
    return success == null || (success != 0 && success != false);
  }

  static Map _asMap(dynamic raw) => raw is Map ? raw : const {};

  static String? _str(Object? value) {
    if (value == null) return null;
    if (value is String) return value.isEmpty ? null : value;
    if (value is num && value.isFinite) return value.toString();
    return null; // objects / lists are treated as missing
  }

  static int? _toInt(Object? value) {
    if (value == null || value == '') return null;
    if (value is int) return value;
    if (value is num && value.isFinite) return value.truncate();
    if (value is String) return int.tryParse(value);
    return null;
  }

  /// x-www-form-urlencoded body; list values repeat the key (languages[]=...).
  static String _form(Map<String, Object?> fields) {
    final pairs = <String>[];
    for (final entry in fields.entries) {
      final value = entry.value;
      if (value == null) continue;
      if (value is List) {
        for (final item in value) {
          pairs.add('${entry.key}=${Uri.encodeQueryComponent(item.toString())}');
        }
      } else {
        pairs.add('${entry.key}=${Uri.encodeQueryComponent(value.toString())}');
      }
    }
    return pairs.join('&');
  }
}
