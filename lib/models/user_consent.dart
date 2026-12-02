class ConsentVersion {
  const ConsentVersion({
    required this.id,
    required this.version,
    required this.title,
    required this.documentUri,
    required this.documentSha256,
  });
  final String id, version, title, documentSha256;
  final Uri documentUri;
  String get identity => '$id:$documentSha256';

  factory ConsentVersion.fromMap(Map<String, dynamic> map) {
    final uri = Uri.tryParse(map['documentUrl'] as String? ?? '');
    final hash = map['documentSha256'];
    if (map['id'] is! String ||
        (map['id'] as String).isEmpty ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        hash is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      throw const FormatException('Invalid published consent document');
    }
    return ConsentVersion(
      id: map['id'] as String,
      version: map['version'] as String,
      title: map['title'] as String,
      documentUri: uri,
      documentSha256: hash,
    );
  }

  bool allowsNavigation(Uri uri) =>
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      uri.host == documentUri.host &&
      uri.port == documentUri.port &&
      uri.path == documentUri.path &&
      uri.query == documentUri.query;
}

class ConsentStatus {
  const ConsentStatus({
    required this.policyRevision,
    required this.enforcementEnabled,
    required this.requiresConsent,
    this.currentVersion,
    this.acceptedVersionId,
    this.acceptedAt,
  });
  final int policyRevision;
  final bool enforcementEnabled, requiresConsent;
  final ConsentVersion? currentVersion;
  final String? acceptedVersionId;
  final DateTime? acceptedAt;

  factory ConsentStatus.fromMap(Map<String, dynamic> map) {
    if (map['policyRevision'] is! int ||
        map['enforcementEnabled'] is! bool ||
        map['requiresConsent'] is! bool) {
      throw const FormatException('Invalid consent status');
    }
    final version = map['currentVersion'] == null
        ? null
        : ConsentVersion.fromMap(
            Map<String, dynamic>.from(map['currentVersion'] as Map),
          );
    final enforced = map['enforcementEnabled'] as bool;
    final required = map['requiresConsent'] as bool;
    if ((enforced && version == null) || (required && !enforced)) {
      throw const FormatException('Inconsistent consent status');
    }
    return ConsentStatus(
      policyRevision: map['policyRevision'] as int,
      enforcementEnabled: enforced,
      requiresConsent: required,
      currentVersion: version,
      acceptedVersionId: map['acceptedVersionId'] as String?,
      acceptedAt: DateTime.tryParse(map['acceptedAt'] as String? ?? ''),
    );
  }
}
