/// Dart replacement for the private `olib_api_plugin` package.
///
/// Public surface (`Book` / `User` / `ApiResponse` / `ZLibraryApi`) mirrors the
/// upstream package; the HTTP layer is ported from the author's public
/// zlib-mcp client (MIT). See the package README for endpoint status.
library olib_api_plugin;

export 'src/models.dart';
export 'src/api.dart';
