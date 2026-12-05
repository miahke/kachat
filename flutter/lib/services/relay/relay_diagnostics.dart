/// Safe diagnostics for relay failures. Exception objects and their metadata
/// can contain credentials, URLs, or message content, so ignore the object.
String safeRelayErrorDiagnostic() => 'socket_error';

/// Deliberately omits relay supplied rejection text, which may contain secrets.
String safeRelayRejectionDiagnostic() => 'relay_rejection';
