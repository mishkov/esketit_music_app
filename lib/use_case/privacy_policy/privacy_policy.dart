final class PrivacyPolicy {
  const PrivacyPolicy({
    required this.version,
    required this.markdown,
    required this.effectiveAt,
    required this.publicUri,
    required this.acceptedAt,
    this.contactEmail,
  });

  final int version;
  final String markdown;
  final DateTime effectiveAt;
  final Uri publicUri;
  final DateTime? acceptedAt;
  final String? contactEmail;
}

enum PrivacyPolicyAcceptance { accepted, policyChanged }
