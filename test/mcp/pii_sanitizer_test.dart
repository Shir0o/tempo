import 'package:flutter_test/flutter_test.dart';
import 'package:tempo/data/models/record.dart';
import 'package:tempo/mcp/pii_sanitizer.dart';

void main() {
  group('PIISanitizer', () {
    late PIISanitizer sanitizer;

    setUp(() {
      sanitizer = PIISanitizer();
    });

    test('replaces contact names following w/ and with with pseudonyms', () {
      final input1 = 'Quarterly review w/ Alice Smith';
      final sanitized1 = sanitizer.sanitize(input1);
      expect(sanitized1, equals('Quarterly review w/ [Contact-1]'));

      final input2 = 'Coffee chat with Bob Jones';
      final sanitized2 = sanitizer.sanitize(input2);
      expect(sanitized2, equals('Coffee chat with [Contact-2]'));
    });

    test('maps repeated contact names to the same consistent pseudonym in a session', () {
      expect(
        sanitizer.sanitize('Sync w/ Alice Smith'),
        equals('Sync w/ [Contact-1]'),
      );
      expect(
        sanitizer.sanitize('Call with Charlie Brown'),
        equals('Call with [Contact-2]'),
      );
      expect(
        sanitizer.sanitize('Follow-up w/ Alice Smith'),
        equals('Follow-up w/ [Contact-1]'),
      );
      expect(
        sanitizer.sanitize('Wrap-up with Charlie Brown'),
        equals('Wrap-up with [Contact-2]'),
      );
    });

    test('masks single-word contact names properly', () {
      expect(
        sanitizer.sanitize('Lunch with Diana'),
        equals('Lunch with [Contact-1]'),
      );
      expect(
        sanitizer.sanitize('Discussion w/ Diana'),
        equals('Discussion w/ [Contact-1]'),
      );
    });

    test('masks email addresses with [EMAIL]', () {
      final input = 'Sent report to alice.smith@example.com and team@tempo.app';
      final sanitized = sanitizer.sanitize(input);
      expect(sanitized, equals('Sent report to [EMAIL] and [EMAIL]'));
    });

    test('masks URLs with [URL]', () {
      final input =
          'Checked https://github.com/flutter/flutter and http://tempo.dev/docs';
      final sanitized = sanitizer.sanitize(input);
      expect(sanitized, equals('Checked [URL] and [URL]'));
    });

    test('masks various phone number formats with [PHONE] without masking dates or times', () {
      expect(
        sanitizer.sanitize('Call at +1-555-123-4567'),
        equals('Call at [PHONE]'),
      );
      expect(
        sanitizer.sanitize('Reach me at 555-123-4567'),
        equals('Reach me at [PHONE]'),
      );
      expect(
        sanitizer.sanitize('Office: (555) 123-4567'),
        equals('Office: [PHONE]'),
      );
      expect(
        sanitizer.sanitize('Direct: 555.123.4567'),
        equals('Direct: [PHONE]'),
      );
      expect(sanitizer.sanitize('UK: +44 20 7946 0958'), equals('UK: [PHONE]'));

      // Crucial: ISO dates, times, and hex colors must NOT be masked as phone numbers
      expect(
        sanitizer.sanitize('Logged session on 2026-10-31'),
        equals('Logged session on 2026-10-31'),
      );
      expect(
        sanitizer.sanitize('Completed at 14:30:00 UTC'),
        equals('Completed at 14:30:00 UTC'),
      );
      expect(
        sanitizer.sanitize('Accent color is #4CAF50'),
        equals('Accent color is #4CAF50'),
      );
    });

    test('masks honorifics and dotted initials together with surnames', () {
      expect(
        sanitizer.sanitize('Meeting w/ Mr. Smith'),
        equals('Meeting w/ [Contact-1]'),
      );
      expect(
        sanitizer.sanitize('Call with Mrs. Jones'),
        equals('Call with [Contact-2]'),
      );
      expect(
        sanitizer.sanitize('Lunch with Ms. Lee'),
        equals('Lunch with [Contact-3]'),
      );
      expect(
        sanitizer.sanitize('Visit with Dr. Patel'),
        equals('Visit with [Contact-4]'),
      );
      expect(
        sanitizer.sanitize('Class with Prof. García'),
        equals('Class with [Contact-5]'),
      );
      expect(
        sanitizer.sanitize('1:1 w/ J.R. Smith'),
        equals('1:1 w/ [Contact-6]'),
      );
      expect(
        sanitizer.sanitize('Sync w/ J.R. Smith'),
        equals('Sync w/ [Contact-6]'),
      );
    });

    test('masks bare 10-digit phone numbers without masking short numbers or timestamps', () {
      expect(sanitizer.sanitize('Call 4155551234'), equals('Call [PHONE]'));
      expect(
        sanitizer.sanitize('Phone: 5551234567'),
        equals('Phone: [PHONE]'),
      );
      expect(sanitizer.sanitize('Count is 12345'), equals('Count is 12345'));
      expect(sanitizer.sanitize('Year 2026'), equals('Year 2026'));
      expect(
        sanitizer.sanitize('Timestamp 1767225600'),
        equals('Timestamp 1767225600'),
      );
      expect(
        sanitizer.sanitize('Order 41555512345'),
        equals('Order 41555512345'),
      );
    });

    test('preserves non-PII comments verbatim', () {
      final comment =
          'Refactoring SQLite database state machine and fixing unit tests';
      expect(sanitizer.sanitize(comment), equals(comment));
    });

    test('handles compound comments with names, emails, URLs, and phones together', () {
      final input =
          'Client meeting w/ Alice Smith (alice@example.com, +1-555-123-4567) about https://client.org/spec';
      final output = sanitizer.sanitize(input);
      expect(
        output,
        equals('Client meeting w/ [Contact-1] ([EMAIL], [PHONE]) about [URL]'),
      );
    });

    test('preserves Contact tag on Record while masking comment', () {
      final record = Record(
        id: 'rec-1',
        activityId: 'act-1',
        startedAtEpochMs: 1000,
        endedAtEpochMs: 2000,
        comment: '1:1 w/ Alice Smith',
        timezoneId: 'UTC',
        createdAtEpochMs: 1000,
        updatedAtEpochMs: 2000,
        tagIds: const ['tag-contact', 'tag-work'],
      );

      final sanitized = sanitizer.sanitizeRecord(record);
      expect(sanitized.comment, equals('1:1 w/ [Contact-1]'));
      expect(sanitized.tagIds, contains('tag-contact'));
      expect(sanitized.tagIds, contains('tag-work'));
    });

    test('returns original string when enabled is false', () {
      final disabledSanitizer = PIISanitizer(enabled: false);
      final input =
          'Meeting w/ Alice Smith at alice@example.com (555-123-4567)';
      expect(disabledSanitizer.sanitize(input), equals(input));
    });

    test('masks every name in a comma-separated list after w/ or with', () {
      expect(
        sanitizer.sanitize('John 4 w/ Sam'),
        equals('John 4 w/ [Contact-1]'),
      );
      expect(
        sanitizer.sanitize('John 4 w/ Sam, Lee'),
        equals('John 4 w/ [Contact-1], [Contact-2]'),
      );
      expect(
        sanitizer.sanitize('Dinner w/ Sam, Lee Park, Ana'),
        equals('Dinner w/ [Contact-1], [Contact-3], [Contact-4]'),
      );
      expect(
        sanitizer.sanitize('Lunch with Ana, Sam'),
        equals('Lunch with [Contact-4], [Contact-1]'),
      );
    });

    test('list masking stops at a non-comma separator', () {
      expect(
        sanitizer.sanitize('w/ Sam, Lee. Then the park'),
        equals('w/ [Contact-1], [Contact-2]. Then the park'),
      );
    });

    test('masks unicode names with apostrophes, hyphens, and initials', () {
      expect(
        sanitizer.sanitize('Dinner w/ José Álvarez'),
        equals('Dinner w/ [Contact-1]'),
      );
      expect(
        sanitizer.sanitize("Call with O'Brien"),
        equals('Call with [Contact-2]'),
      );
      expect(
        sanitizer.sanitize('Lunch w/ Jean-Luc Picard'),
        equals('Lunch w/ [Contact-3]'),
      );
      expect(
        sanitizer.sanitize('1:1 w/ A. B. Smith'),
        equals('1:1 w/ [Contact-4]'),
      );
      expect(
        sanitizer.sanitize('Sync with D’Angelo'),
        equals('Sync with [Contact-5]'),
      );
    });

    test('masks multi-word names and stops before and or trailing prose', () {
      expect(
        sanitizer.sanitize('Lunch with Mary Jane Watson'),
        equals('Lunch with [Contact-1]'),
      );
      expect(
        sanitizer.sanitize('Call with Mary Jane Watson about tomorrow'),
        equals('Call with [Contact-1] about tomorrow'),
      );
      expect(
        sanitizer.sanitize('Coffee with Mary Jane Watson and Bob Lee at noon'),
        equals('Coffee with [Contact-1] and [Contact-2] at noon'),
      );
    });

    test('masks names separated by ampersand or "and"', () {
      expect(
        sanitizer.sanitize('Coffee w/ Ana & Lee'),
        equals('Coffee w/ [Contact-1] & [Contact-2]'),
      );
      expect(
        sanitizer.sanitize('Lunch with Ana and Lee'),
        equals('Lunch with [Contact-1] and [Contact-2]'),
      );
    });

    test('masks names in an Oxford-comma list', () {
      expect(
        sanitizer.sanitize('Coffee with Alice, Bob, and Carol'),
        equals('Coffee with [Contact-1], [Contact-2], and [Contact-3]'),
      );
      expect(
        sanitizer.sanitize('Lunch w/ Alice, Bob and Carol'),
        equals('Lunch w/ [Contact-1], [Contact-2] and [Contact-3]'),
      );
    });

    test('reset clears contact counter and mapping', () {
      sanitizer.sanitize('w/ Alice Smith');
      expect(sanitizer.contactMap['alice smith'], equals('[Contact-1]'));

      sanitizer.reset();
      expect(sanitizer.contactMap, isEmpty);

      sanitizer.sanitize('w/ Bob Jones');
      expect(sanitizer.contactMap['bob jones'], equals('[Contact-1]'));
    });
  });
}
