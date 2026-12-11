import 'package:ai_voice_dictator/services/operational_monitor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('classifies recoverable live and Gemini failures', () {
    expect(
      operationalIssueCode(
        'Live +1200ms socket upgrade failed type=TimeoutException httpStatus=null',
      ),
      'live_connection_failed',
    );
    expect(
      operationalIssueCode('Live +5000ms drain timeout socketState=1 frames=0'),
      'live_response_timeout',
    );
    expect(
      operationalIssueCode(
        'Gemini full: stream failed SocketException; fallback to unary 900ms',
      ),
      'gemini_stream_failed',
    );
    expect(
      operationalIssueCode('Gemini full: unary HTTP 503 1200ms'),
      'gemini_http_error',
    );
  });

  test('does not report normal progress events', () {
    expect(operationalIssueCode('Live +420ms socket ready'), isNull);
    expect(operationalIssueCode('Gemini full: unary HTTP 200 800ms'), isNull);
    expect(
      operationalIssueCode('After stop: full request complete 900ms'),
      isNull,
    );
  });
}
