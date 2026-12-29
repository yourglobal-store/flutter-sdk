// The word a build sends as X-App-Platform: ios, android, macos, windows or linux where dart:io
// runs, web in a browser, and nothing anywhere else (Fuchsia, a server). The backend splits its
// figures by it and never refuses a request over it.
export 'platform_name_none.dart'
    if (dart.library.io) 'platform_name_io.dart'
    if (dart.library.js_interop) 'platform_name_web.dart';
