import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/logic/expression.dart';

void main() {
  test('單一數字', () {
    expect(evaluateAmount('120'), 120);
    expect(evaluateAmount('1,200'), 1200);
  });

  test('加減乘除與優先順序', () {
    expect(evaluateAmount('120+45'), 165);
    expect(evaluateAmount('100-20*2'), 60);
    expect(evaluateAmount('(500-20)/2'), 240);
    expect(evaluateAmount('3×85'), 255);
    expect(evaluateAmount('100÷3'), 33); // 四捨五入
  });

  test('不完整或不合法的算式回傳 null', () {
    expect(evaluateAmount(''), isNull);
    expect(evaluateAmount('120+'), isNull);
    expect(evaluateAmount('(1+2'), isNull);
    expect(evaluateAmount('5/0'), isNull);
    expect(evaluateAmount('abc'), isNull);
  });

  test('結果不是正數回傳 null', () {
    expect(evaluateAmount('0'), isNull);
    expect(evaluateAmount('10-20'), isNull);
  });

  test('looksLikeExpression', () {
    expect(looksLikeExpression('120'), isFalse);
    expect(looksLikeExpression('120+5'), isTrue);
  });
}
