import 'package:dio/dio.dart';
import '../config/env.dart';

/// Reject foreign origins before credentials are read. Automatic redirects are
/// disabled because adapters can follow them without re-running interceptors.
class ApiEnvironmentInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    try {
      Env.requireApiOrigin(options.uri);
      options.followRedirects = false;
      handler.next(options);
    } catch (error) {
      handler.reject(DioException(requestOptions: options, error: error));
    }
  }
}
