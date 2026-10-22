enum ApiErrorType {
  configuration,
  unsupported,
  authentication,
  permission,
  rateLimit,
  quota,
  invalidRequest,
  server,
  network,
  timeout,
  protocol,
  cancelled,
}

/// Safe diagnostic fields only: never retains Dio's request, headers or body.
class ApiException implements Exception {
  final ApiErrorType type;
  final String message;
  final int? statusCode;
  final String? providerCode;
  final String? requestId;
  final Duration? retryAfter;

  const ApiException(
    this.type,
    this.message, {
    this.statusCode,
    this.providerCode,
    this.requestId,
    this.retryAfter,
  });

  bool get mayRetry => [
    ApiErrorType.network,
    ApiErrorType.timeout,
    ApiErrorType.rateLimit,
    ApiErrorType.server,
  ].contains(type);

  ApiException withRequestId(String? value) => ApiException(
    type,
    message,
    statusCode: statusCode,
    providerCode: providerCode,
    requestId: requestId ?? value,
    retryAfter: retryAfter,
  );

  @override
  String toString() =>
      'ApiException(${type.name}, status: $statusCode, code: $providerCode)';
}
