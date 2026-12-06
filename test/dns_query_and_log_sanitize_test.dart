import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/util/log_text.dart';
import 'package:meridian/core/models/dns_query_result.dart';

void main() {
  group('sanitizeLogText', () {
    test('removes ANSI color sequences', () {
      expect(sanitizeLogText('\x1b[32mINFO\x1b[0m started'), 'INFO started');
    });

    test('removes control chars and normalizes CRLF', () {
      expect(sanitizeLogText('line1\r\nline2\x07'), 'line1\nline2');
    });

    test('keeps CJK and normal spaces intact', () {
      expect(sanitizeLogText('核心已启动 ok'), '核心已启动 ok');
    });
  });

  group('DnsQueryResult.fromJson', () {
    test('parses answers with string type and numeric status', () {
      final r = DnsQueryResult.fromJson(<String, dynamic>{
        'Status': 0,
        'Question': [
          {'name': 'example.com.', 'type': 'A'},
        ],
        'Server': '8.8.8.8:53',
        'Answer': [
          {
            'name': 'example.com.',
            'type': 'A',
            'TTL': 300,
            'data': '93.184.216.34',
          },
        ],
      });
      expect(r.status, 'NOERROR');
      expect(r.questionName, 'example.com.');
      expect(r.questionType, 'A');
      expect(r.server, '8.8.8.8:53');
      expect(r.answers.length, 1);
      expect(r.answers.first.ttl, 300);
      expect(r.answers.first.data, '93.184.216.34');
      expect(r.hasAnswers, true);
    });

    test('numeric record type maps to label; empty answers', () {
      final r = DnsQueryResult.fromJson(<String, dynamic>{
        'Status': 'NXDOMAIN',
        'Question': [
          {'name': 'none.', 'type': 28},
        ],
        'Answer': <dynamic>[],
      });
      expect(r.status, 'NXDOMAIN');
      expect(r.questionType, 'AAAA');
      expect(r.hasAnswers, false);
    });
  });
}
