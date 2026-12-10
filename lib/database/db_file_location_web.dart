/// Web keeps its database in the browser, so there is no file path.
Future<String> nativeDatabasePath() async =>
    throw UnsupportedError('No database file on the web');
