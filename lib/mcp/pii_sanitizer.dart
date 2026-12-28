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
    r'(?:(?:\+\d{1,3}[\s.-]?)?(?:\(\d{2,4}\)[\s.-]?|\d{2,4}[\s.-])\d{3,4}[\s.-]\d{3,4}\b|(?:\+\d{10,14})\b|\b[2-9]\d{9}\b)',
  );

  /// One or more dotted uppercase initials such as `A.` or `J.R.`.
  static const String _initial = r"(?:\p{Lu}\.)+";

  /// Honorific/title abbreviations with periods, such as `Dr.`.
  static const String _honorific = r"(?:Mr|Mrs|Ms|Dr|Prof)\.";

  /// A capitalized name word (case-sensitive so lowercase prose is not
  /// swallowed into a name).
  static const String _capitalizedNameWord = r"[\p{Lu}\p{Lt}][\p{L}\p{M}'’\-]*";

  /// Lowercase name particles such as `de la Cruz` or `van der Berg`.
  static const String _nameParticle =
      r"(?:de|del|della|la|le|van|von|der|den|da|di|du|bin|ibn|al|el|ter|ten)";

  static const String _nameCore = "(?:$_initial|$_capitalizedNameWord)";

  /// One or more capitalized words or initials, each optionally preceded by
  /// lowercase particles. Lowercase prose words that are not particles stop
  /// the match.
  static const String _namePattern =
      "(?:$_honorific\\s+)?"
      "(?:$_nameParticle\\s+)*$_nameCore"
      "(?:\\s+(?:$_nameParticle\\s+)*$_nameCore)*";

  /// Separators between names in a list: comma, ampersand, or "and" (including
  /// an optional Oxford comma before "and").
  static const String _separatorPattern =
      r"(?:\s*,\s*|\s*&\s*|\s*,?\s+[Aa][Nn][Dd]\s+)";

  static final RegExp _contactMarkerRegex = RegExp(
    '(\\b(?:[Ww]\\/|[Ww][Ii][Tt][Hh])\\s+)($_namePattern)'
    '((?:$_separatorPattern$_namePattern)*)',
    unicode: true,
  );

  /// One separator + name continuation inside a matched name list.
  static final RegExp _listNameRegex = RegExp(
    '($_separatorPattern)($_namePattern)',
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
