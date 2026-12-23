import 'package:flutter_test/flutter_test.dart';
import 'package:mysecrets/generator/password_generator.dart';

void main() {
  test('typed password estimate reflects content', () {
    expect(PasswordGenerator.estimateBits(''), 0);
    expect(PasswordGenerator.estimateBits('aaaaaaaaaaaaaaaaaaaa'),
        lessThan(10));
    expect(PasswordGenerator.estimateBits('12345678'), lessThan(10));
    final strong = PasswordGenerator.estimateBits('k9#Vq2!xTz7&Lm4@Wp8s');
    expect(PasswordGenerator.labelFor(strong), isNot(StrengthLabel.weak));
  });
}
