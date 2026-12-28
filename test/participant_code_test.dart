import 'package:flutter_test/flutter_test.dart';
import 'package:lab_protocol_timer/models/participant_code.dart';

void main() {
  test('a number, or the code written another way, is the code of the study', () {
    for (final typed in ['8', '008', '0008', ' 8 ', 'R4H008', 'R4H08', 'r4h8', 'R4H_8', 'R4H-008', 'R4H 8', 'r4h_008']) {
      expect(ParticipantCode.normalize(typed, 'R4H'), 'R4H008', reason: '«$typed»');
    }
    expect(ParticipantCode.normalize('1', 'R4H'), 'R4H001');
    expect(ParticipantCode.normalize('123', 'R4H'), 'R4H123');
    expect(ParticipantCode.normalize('12', 'WG'), 'WG012');
    expect(ParticipantCode.normalize('0', 'R4H'), 'R4H000');
    // A number of more than three digits keeps them all.
    expect(ParticipantCode.normalize('1234', 'R4H'), 'R4H1234');
  });

  test('the code of a code is itself', () {
    for (final typed in ['8', 'R4H_8', 'R4H1234', 'P01', 'WG012', '']) {
      final code = ParticipantCode.normalize(typed, 'R4H');
      expect(ParticipantCode.normalize(code, 'R4H'), code, reason: '«$typed»');
    }
  });

  test('a text that is not the study and a number stays as typed', () {
    expect(ParticipantCode.normalize(' P01 ', 'R4H'), 'P01');
    expect(ParticipantCode.normalize('WG012', 'R4H'), 'WG012', reason: 'the code of another study');
    expect(ParticipantCode.normalize('R4H', 'R4H'), 'R4H');
    expect(ParticipantCode.normalize('R4H_8b', 'R4H'), 'R4H_8b');
    expect(ParticipantCode.normalize('8-2', 'R4H'), '8-2');
    expect(ParticipantCode.normalize('8 9', 'R4H'), '8 9');
    expect(ParticipantCode.normalize('', 'R4H'), '');
    expect(ParticipantCode.normalize('   ', 'R4H'), '');
  });

  test('without a study nothing is added', () {
    expect(ParticipantCode.normalize(' 008 ', null), '008');
    expect(ParticipantCode.normalize('8', ''), '8');
    expect(ParticipantCode.normalize('R4H_8', ' '), 'R4H_8');
  });
}
