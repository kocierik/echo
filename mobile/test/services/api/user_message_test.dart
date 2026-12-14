import 'package:echo_app/services/api/api_exception.dart';
import 'package:flutter_test/flutter_test.dart';

ApiException _error(String code, String message) =>
    ApiException(statusCode: null, code: code, message: message, retryable: true);

void main() {
  test('the server says nothing useful: plain words, or the screen\'s own', () {
    expect(userMessage(_error('offline', 'The server could not be reached: x'), 'f'),
        'No connection. Check the internet and try again.');
    expect(userMessage(_error('timeout', 'The request timed out.'), 'f'),
        'Echo is taking too long. Try again.');
    expect(userMessage(_error('http', 'Request failed with HTTP 400.'), 'Could not load.'),
        'Could not load.');
    expect(userMessage(_error('validation', 'At most 4 other languages.'), 'f'),
        'At most 4 other languages.');
  });
}
