import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../core/constants/app_config.dart';
import 'package:http/http.dart' as http;
import '../models/hadith.dart';
import '../models/hadith_details.dart';
import '../models/search_params.dart';
import '../models/search_option.dart';
import 'telemetry/telemetry_service.dart';
import 'retry_get.dart';

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  // Keep one persistent client per Zone so production reuses TCP/TLS
  // keep-alive connections while http.runWithClient tests remain isolated.
  final _clients = Expando<http.Client>('apiServiceClient');

  http.Client _activeClient() => _clients[Zone.current] ??= http.Client();

  String get _baseUrl => hadithApiBaseUrl.replaceFirst(RegExp(r'/+$'), '');
  // The deployed API has a 60-second request deadline. Allow transit time too.
  static const requestTimeout = Duration(seconds: 65);

  Future<ApiResult<List<Hadith>>> searchHadith(SearchParams params) {
    final properties = <String, Object>{
      'query': params.keyword,
      'excluded_words': params.excludedWords,
      'query_length': params.keyword.trim().length,
      'has_excluded_words': params.excludedWords.trim().isNotEmpty,
      'page': params.page,
      'search_way': params.searchWay.apiCode,
      'search_range': params.searchRange.apiCode,
      'specialist': params.specialist,
      for (final filter in SearchFilter.values)
        (filter == SearchFilter.grade ? 'grade' : filter.endpoint):
            (params.filters[filter] ?? const <SearchOption>[])
                .map((option) => option.apiCode)
                .toList(),
    };
    if (params.page == 1) {
      TelemetryService.event('search_submitted', properties);
    }
    return _get(
      '/v1/site/hadith/search',
      operation: 'search',
      event: params.page == 1 ? 'search_completed' : 'pagination_completed',
      query: params.toQueryParams(),
      properties: properties,
      parse: (json) {
        if (json is! Map) {
          throw const FormatException('Expected a JSON object');
        }
        final metadata = json['metadata'];
        if (params.exclusions.values.any((options) => options.isNotEmpty) &&
            (metadata is! Map || metadata['exclusionsApplied'] != true)) {
          return ApiResult.error(ApiError.unsupportedFilters);
        }
        final result = _parseHadiths(json);
        return ApiResult.success(result.data!, hasNextPage: result.hasNextPage);
      },
    );
  }

  Future<ApiResult<List<SearchOption>>> getFilterOptions(String kind) => _get(
    '/v1/data/${Uri.encodeComponent(kind)}',
    operation: 'filter_catalog',
    event: 'filter_catalog_completed',
    timeout: const Duration(seconds: 15),
    decode: (body) => compute(SearchOption.decodeCatalog, body),
    parse: (options) => ApiResult.success(options as List<SearchOption>),
  );

  Future<ApiResult<List<Hadith>>> getSimilarHadith(String hadithId) {
    TelemetryService.event('similar_hadith_requested', {'hadith_id': hadithId});
    return _get(
      '/v1/site/hadith/similar/${Uri.encodeComponent(hadithId)}',
      operation: 'similar_hadith',
      event: 'similar_hadith_completed',
      properties: {'hadith_id': hadithId},
      parse: _parseHadiths,
    );
  }

  Future<ApiResult<Hadith>> getAlternateHadith(String hadithId) => _get(
    '/v1/site/hadith/alternate/${Uri.encodeComponent(hadithId)}',
    operation: 'alternate_hadith',
    event: 'alternate_hadith_completed',
    properties: {'hadith_id': hadithId},
    parse: (json) {
      final data = json is Map ? json['data'] : null;
      return data is! Map<String, dynamic>
          ? ApiResult.error(ApiError.notFound)
          : ApiResult.success(Hadith.fromJson(data));
    },
  );

  Future<ApiResult<HadithOrigins>> getHadithOrigins(String hadithId) => _get(
    '/v1/site/hadith/usul/${Uri.encodeComponent(hadithId)}',
    operation: 'hadith_origins',
    event: 'hadith_origins_completed',
    properties: {'hadith_id': hadithId},
    parse: (json) {
      final data = json is Map ? json['data'] : null;
      final origins = data is Map ? data['usulHadith'] : null;
      return origins is! Map<String, dynamic>
          ? ApiResult.error(ApiError.notFound)
          : ApiResult.success(HadithOrigins.fromJson(origins));
    },
  );

  Future<ApiResult<BookDetails>> getBookDetails(String bookId) => _get(
    '/v1/site/book/${Uri.encodeComponent(bookId)}',
    operation: 'book_details',
    event: 'book_details_completed',
    properties: {'book_id': bookId},
    parse: (json) {
      final data = json is Map ? json['data'] : null;
      return data is! Map<String, dynamic>
          ? ApiResult.error(ApiError.notFound)
          : ApiResult.success(BookDetails.fromJson(data));
    },
  );

  Future<ApiResult<ScholarDetails>> getScholarDetails(String scholarId) => _get(
    '/v1/site/mohdith/${Uri.encodeComponent(scholarId)}',
    operation: 'scholar_details',
    event: 'scholar_details_completed',
    properties: {'scholar_id': scholarId},
    parse: (json) {
      final data = json is Map ? json['data'] : null;
      return data is! Map<String, dynamic>
          ? ApiResult.error(ApiError.notFound)
          : ApiResult.success(ScholarDetails.fromJson(data));
    },
  );

  Future<ApiResult<String>> getSharh(String sharhId) {
    TelemetryService.event('explanation_requested', {'sharh_id': sharhId});
    return _get(
      '/v1/site/sharh/${Uri.encodeComponent(sharhId)}',
      operation: 'explanation',
      event: 'explanation_completed',
      properties: {'sharh_id': sharhId},
      parse: (json) {
        final data = json is Map ? json['data'] : null;
        final sharhMeta = data is Map ? data['sharhMetadata'] : null;
        final sharh = sharhMeta is Map && sharhMeta['sharh'] is String
            ? sharhMeta['sharh'] as String
            : null;
        return sharh == null || sharh.isEmpty
            ? ApiResult.error(ApiError.notFound)
            : ApiResult.success(sharh);
      },
    );
  }

  Future<ApiResult<Hadith>> getHadithById(String hadithId) => _get(
    '/v1/site/hadith/${Uri.encodeComponent(hadithId)}',
    operation: 'hadith_metadata',
    event: 'hadith_metadata_completed',
    properties: {'hadith_id': hadithId},
    parse: (json) {
      final data = json is Map ? json['data'] : null;
      return data is! Map<String, dynamic>
          ? ApiResult.error(ApiError.notFound)
          : ApiResult.success(Hadith.fromJson(data));
    },
  );

  ApiResult<List<Hadith>> _parseHadiths(dynamic json) {
    if (json is! Map ||
        json['metadata'] is! Map<String, dynamic> ||
        json['data'] is! List) {
      throw const FormatException('Unexpected hadith list payload');
    }
    final metadata = json['metadata'] as Map<String, dynamic>;
    final hadiths = (json['data'] as List)
        .whereType<Map<String, dynamic>>()
        .map(Hadith.fromJson)
        .toList();
    final hasNextPage = metadata['hasNextPage'] is bool
        ? metadata['hasNextPage'] as bool
        : null;
    final totalPages = metadata['totalPages'] is num
        ? metadata['totalPages'] as num
        : null;
    final page = metadata['page'] is num ? metadata['page'] as num : null;
    return ApiResult.success(
      hadiths,
      hasNextPage:
          hasNextPage ??
          (totalPages != null && page != null && page < totalPages),
    );
  }

  Future<ApiResult<T>> _get<T>(
    String path, {
    required String operation,
    required String event,
    required ApiResult<T> Function(dynamic) parse,
    FutureOr<dynamic> Function(String) decode = jsonDecode,
    Map<String, Object>? query,
    Map<String, Object> properties = const {},
    Duration timeout = requestTimeout,
  }) async {
    final analytics = TelemetryService.instance?.analyticsEnabled ?? false;
    final diagnostics = TelemetryService.instance?.diagnosticsEnabled ?? false;
    final timer = Stopwatch()..start();
    String? host;
    Map<String, Object> failureDetails() => {
      if (host != null) 'host': host!,
      'duration_ms': timer.elapsedMilliseconds,
    };
    int? statusCode;
    ApiResult<T> result;
    try {
      result = await TelemetryService.trace('api.$operation', () async {
        final url = Uri.parse('$_baseUrl$path').replace(queryParameters: query);
        host = url.host;
        final client = _activeClient();
        Completer<void>? activeAbort;
        Future<http.Response> request() {
          final abort = Completer<void>();
          activeAbort = abort;
          final httpRequest = http.AbortableRequest(
            'GET',
            url,
            abortTrigger: abort.future,
          );
          return client.send(httpRequest).then(http.Response.fromStream);
        }

        void abortActive() {
          final abort = activeAbort;
          if (abort != null && !abort.isCompleted) abort.complete();
        }

        final http.Response response = await switch (operation) {
          'book_details' => retryGet(
            request,
            timeout,
            retryStatusCodes: const {500},
            onTimeout: abortActive,
          ),
          'filter_catalog' => retryGet(
            request,
            timeout,
            retryStatusCodes: const {},
            onTimeout: abortActive,
          ),
          _ => request().timeout(
            timeout,
            onTimeout: () {
              abortActive();
              throw TimeoutException('GET', timeout);
            },
          ),
        };
        statusCode = response.statusCode;
        if (response.statusCode == 408 || response.statusCode == 504) {
          return ApiResult<T>.error(ApiError.timeout);
        }
        if (response.statusCode == 404) {
          return ApiResult<T>.error(ApiError.notFound);
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          if (diagnostics) {
            TelemetryService.report(
              StateError('HTTP failure'),
              StackTrace.current,
              'api.$operation.http_${response.statusCode}',
              details: {
                ...failureDetails(),
                'status_code': response.statusCode,
                if (response.headers['x-vercel-id'] case final String id)
                  'vercel_request_id': id,
              },
            );
          }
          return ApiResult<T>.error(ApiError.unknown);
        }
        return parse(await decode(utf8.decode(response.bodyBytes)));
      });
    } on http.ClientException {
      result = ApiResult.error(ApiError.noConnection);
    } on TimeoutException {
      result = ApiResult.error(ApiError.timeout);
    } catch (error, stack) {
      if (diagnostics) {
        TelemetryService.report(
          error,
          stack,
          'api.$operation',
          details: {
            ...failureDetails(),
            if (statusCode != null) 'status_code': statusCode!,
            if (error is HandshakeException && error.osError != null)
              'tls_error_code': error.osError!.errorCode,
          },
        );
      }
      result = ApiResult.error(
        error is HandshakeException ? ApiError.noConnection : ApiError.unknown,
      );
    }
    final outcomeProperties = <String, Object>{
      'operation': operation,
      'outcome': result.error?.name ?? 'success',
      'duration_ms': timer.elapsedMilliseconds,
      if (statusCode != null) 'status_code': statusCode!,
      if (result.data is List) 'result_count': (result.data as List).length,
    };
    if (analytics) {
      TelemetryService.event(event, {...properties, ...outcomeProperties});
    }
    return result;
  }
}

/// Result wrapper for API calls.
class ApiResult<T> {
  final T? data;
  final ApiError? error;
  final bool? hasNextPage;

  ApiResult._({this.data, this.error, this.hasNextPage});

  factory ApiResult.success(T data, {bool? hasNextPage}) =>
      ApiResult._(data: data, hasNextPage: hasNextPage);
  factory ApiResult.error(ApiError error) => ApiResult._(error: error);

  bool get isSuccess => error == null;
  bool get isError => error != null;
}

/// API error types.
enum ApiError {
  noConnection,
  timeout,
  notFound,
  unsupportedFilters,
  unknown;

  /// Arabic error title.
  String get arabicTitle {
    switch (this) {
      case ApiError.noConnection:
        return 'خطأ بالإتصال بالإنترنت';
      case ApiError.timeout:
        return 'نفذ الوقت';
      case ApiError.notFound:
        return 'لا توجد نتائج';
      case ApiError.unsupportedFilters:
        return 'يحتاج خادم البحث إلى تحديث لدعم استبعاد عوامل التصفية';
      case ApiError.unknown:
        return 'خطأ غير متوقع';
    }
  }

  /// Arabic error description.
  String get arabicDescription {
    switch (this) {
      case ApiError.noConnection:
        return 'تأكد من إتصالك بالإنترنت وأعد المحاولة';
      case ApiError.timeout:
        return 'تأكد من إتصالك بإنترنت مستقر وأعد المحاولة';
      case ApiError.notFound:
        return 'استخدم كلمات أو إعدادات أخرى';
      case ApiError.unsupportedFilters:
        return 'حدّث الخادم أو اختر عددًا أقل من الخيارات للبحث';
      case ApiError.unknown:
        return 'حدث خطأ غير متوقع، حاول مرة أخرى';
    }
  }
}
