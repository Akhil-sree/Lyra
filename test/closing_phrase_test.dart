import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/closing_phrase.dart';

void main() {
  for (final s in [
    'bye',
    'Goodbye!',
    'Bye bye Lyra',
    'Good night',
    'okay good night Lyra',
    'See you',
    "I'll see you tomorrow",
    'I will see you later',
    'ok talk to you later',
    'thank you so much see you',
    "I'm going to the market now, bye",
    'I have to go to college bye',
    'end the call',
    'please end the call',
    'can you end the call now',
    'stop conversation',
  ]) {
    test('ends the call: "$s"', () => expect(isClosingPhrase(s), isTrue));
  }

  for (final s in [
    '',
    'Did you see your friend yesterday',
    'I want to see you',
    'When will I see you again',
    'How do I say goodbye',
    'What does good night mean',
    'I had a good night',
    'He left without saying goodbye',
    'Goodbye is a hard word to spell',
    'How do I politely end the call',
    'My boss told me to end the call',
    'We should talk later about grammar',
    'Tell me about later',
  ]) {
    test('keeps talking: "$s"', () => expect(isClosingPhrase(s), isFalse));
  }
}
