import '../data/models/record.dart';

/// Deterministic PII Sanitizer for the Tempo MCP Server.
///
/// Implements deterministic redaction:
/// 1. Masks contact names following `w/` and `with ` markers into session-consistent
///    pseudonyms (`[Contact-1]`, `[Contact-2]`, etc.).
/// 2. Masks email addresses (`[EMAIL]`).
/// 3. Masks phone numbers (`[PHONE]`).
/// 4. Masks URLs (`[URL]`).
/// 5. Preserves the `"Contact"` tag so LLMs understand relational time was spent
///    without exposing real identities.
class PIISanitizer {
  final bool enabled;
  final Map<String, String> _contactMap = {};
  int _contactCounter = 0;

  static final RegExp _urlRegex = RegExp(
    r'https?:\/\/[^\s()<>]+',
    caseSensitive: false,
  );

  static final RegExp _emailRegex = RegExp(
    r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b',
  );

  static final RegExp _phoneRegex = RegExp(
    r'(?:(?:\+\d{1,3}[\s.-]?)?(?:\(\d{2,4}\)[\s.-]?|\d{2,4}[\s.-])\d{3,4}[\s.-]\d{3,4}\b|(?:\+\d{10,14})\b)',
  );

  /// A single name word: Unicode letters and combining marks, with internal
  /// apostrophes (straight or curly) and hyphens.
  static const String _nameWord = r"[\p{L}\p{M}][\p{L}\p{M}'’\-]*";

  /// An initial such as `A.`, which may sit before, between, or after words.
  static const String _initial = r"\p{L}\.";

  /// A capitalized name word for additional words past the third.
  static const String _capitalizedNameWord =
      r"[\p{Lu}\p{Lt}][\p{L}\p{M}'’\-]*";

  /// Up to three words, with further capitalized words, and any number of
  /// initials around them. A trailing "and" is a list separator, never a
  /// word of a name, and lowercase words after the third stop trailing prose.
  static const String _namePattern =
      "(?:$_initial\\s+)*$_nameWord(?:\\s+$_initial)*"
      "(?:\\s+(?!and\\b)$_nameWord)?(?:\\s+(?!and\\b)$_nameWord)?"
      "(?:\\s+(?!and\\b)$_capitalizedNameWord)*(?:\\s+$_initial)*";

  /// Separators between names in a list: comma, ampersand, or "and".
  static const String _separatorPattern = r"(?:\s*,\s*|\s*&\s*|\s+and\s+)";

  static final RegExp _contactMarkerRegex = RegExp(
    '(\\b(?:w\\/|with)\\s+)($_namePattern)'
    '((?:$_separatorPattern$_namePattern)*)',
    caseSensitive: false,
    unicode: true,
  );

  /// One separator + name continuation inside a matched name list.
  static final RegExp _listNameRegex = RegExp(
    '($_separatorPattern)($_namePattern)',
    caseSensitive: false,
    unicode: true,
  );

  PIISanitizer({this.enabled = true});

  /// Map of known real names (lowercased) to session pseudonyms.
  Map<String, String> get contactMap => Map.unmodifiable(_contactMap);

  /// Resets the session pseudonyms mapping.
  void reset() {
    _contactMap.clear();
    _contactCounter = 0;
  }

  /// Sanitizes a comment string. If [enabled] is false or the comment is empty,
  /// returns the input unmodified.
  String sanitize(String comment) {
    if (!enabled || comment.isEmpty) {
      return comment;
    }

    // Step 1: Redact URLs first to prevent URL paths from matching other rules.
    var result = comment.replaceAllMapped(_urlRegex, (match) => '[URL]');

    // Step 2: Redact Emails.
    result = result.replaceAllMapped(_emailRegex, (match) => '[EMAIL]');

    // Step 3: Redact Phone Numbers.
    result = result.replaceAllMapped(_phoneRegex, (match) => '[PHONE]');

    // Step 4: Deterministically pseudonymize contact names following w/ or with.
    result = result.replaceAllMapped(_contactMarkerRegex, (match) {
      final prefix = match.group(1)!;
      final first = _pseudonymFor(match.group(2)!);
      final rest = match
          .group(3)!
          .replaceAllMapped(
            _listNameRegex,
            (m) => '${m.group(1)}${_pseudonymFor(m.group(2)!)}',
          );
      return '$prefix$first$rest';
    });

    return result;
  }

  String _pseudonymFor(String rawName) {
    return _contactMap.putIfAbsent(rawName.trim().toLowerCase(), () {
      _contactCounter++;
      return '[Contact-$_contactCounter]';
    });
  }

  /// Sanitizes the comment of a [Record], preserving all tags (including "Contact").
  Record sanitizeRecord(Record record) {
    if (!enabled) return record;
    return record.copyWith(comment: sanitize(record.comment));
  }

  /// Sanitizes comments across a list of [Record]s.
  List<Record> sanitizeRecords(List<Record> records) {
    if (!enabled) return records;
    return records.map(sanitizeRecord).toList();
  }
}
