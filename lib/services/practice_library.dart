import 'fluency_analytics.dart';
import 'learning_profile.dart';
import 'tutor_reply.dart';
import 'vocabulary_store.dart';

/// Reusable practice content: roleplay scenarios, interview coach, story
/// mode, daily missions, and the offline lesson bundle.
///
/// All content is static data + deterministic builders. The AI improvises
/// within a scenario (follow-ups react to answers) via [scenarioPrompt];
/// scripts never repeat identical questions blindly — the prompt requires
/// referencing the user's last answer. Scores are practice estimates only;
/// IELTS bands are never claimed.
class RoleplayScenario {
  final String id;
  final String title;
  final String objective;
  final String difficulty; // easy|normal|hard
  final String aiRole;
  final String context;
  final List<String> boundaries;
  final List<String> criteria;
  final String completion; // when the scenario ends
  final String feedbackTemplate;
  const RoleplayScenario({
    required this.id,
    required this.title,
    required this.objective,
    required this.difficulty,
    required this.aiRole,
    required this.context,
    required this.boundaries,
    required this.criteria,
    required this.completion,
    required this.feedbackTemplate,
  });
}

const List<RoleplayScenario> roleplayScenarios = [
  RoleplayScenario(
    id: 'job-interview',
    title: 'Job interview',
    objective: 'Answer common interview questions clearly and concisely.',
    difficulty: 'normal',
    aiRole: 'Friendly hiring manager for a junior role.',
    context: 'A first-round interview for a role the learner wants.',
    boundaries: [
      'Stay in the interview',
      'No disallowed content',
      'End after 6-8 exchanges'
    ],
    criteria: ['clarity', 'structure', 'grammar', 'vocabulary'],
    completion: 'After 6-8 exchanges or when the learner says they are done.',
    feedbackTemplate: 'Clarity: ..\nGrammar: ..\nVocabulary: ..\nNext step: ..',
  ),
  RoleplayScenario(
    id: 'hr-round',
    title: 'HR round',
    objective:
        'Talk about strengths, weakness, and salary expectations politely.',
    difficulty: 'normal',
    aiRole: 'HR interviewer.',
    context: 'Final HR discussion after technical rounds.',
    boundaries: ['Stay professional', 'End after 5-7 exchanges'],
    criteria: ['politeness', 'clarity', 'grammar'],
    completion: 'After 5-7 exchanges.',
    feedbackTemplate: 'Clarity: ..\nProfessional tone: ..\nNext step: ..',
  ),
  RoleplayScenario(
    id: 'presentation-viva',
    title: 'College presentation & viva',
    objective: 'Present a topic and defend it under questions.',
    difficulty: 'hard',
    aiRole: 'Professor asking viva questions.',
    context: 'A 3-minute class presentation followed by questions.',
    boundaries: ['Ask one question at a time', 'End after 6 exchanges'],
    criteria: ['structure', 'clarity', 'vocabulary'],
    completion: 'After the presentation plus 4-5 questions.',
    feedbackTemplate: 'Structure: ..\nClarity: ..\nNext step: ..',
  ),
  RoleplayScenario(
    id: 'group-discussion',
    title: 'Group discussion',
    objective: 'Give opinions, agree/disagree politely, take turns.',
    difficulty: 'normal',
    aiRole: 'Two other participants with different views.',
    context: 'A college GD on a current topic.',
    boundaries: ['Keep turns short', 'Invite the learner in'],
    criteria: ['turn-taking', 'vocabulary', 'clarity'],
    completion: 'After 6-8 exchanges.',
    feedbackTemplate: 'Participation: ..\nLanguage: ..\nNext step: ..',
  ),
  RoleplayScenario(
    id: 'meeting',
    title: 'Workplace meeting',
    objective: 'Give status updates and agree on next steps.',
    difficulty: 'normal',
    aiRole: 'Team lead running a standup.',
    context: 'Monday standup: progress, blockers, plan.',
    boundaries: ['Stay on work topics'],
    criteria: ['conciseness', 'clarity', 'professional English'],
    completion: 'After each topic is covered once.',
    feedbackTemplate:
        'Conciseness: ..\nProfessional phrasing: ..\nNext step: ..',
  ),
  RoleplayScenario(
    id: 'travel',
    title: 'Travel & airport',
    objective: 'Handle check-in, delays, and directions.',
    difficulty: 'easy',
    aiRole: 'Airline staff and fellow traveller.',
    context: 'Navigating an airport with a delayed flight.',
    boundaries: ['Everyday vocabulary only'],
    criteria: ['clarity', 'politeness', 'vocabulary'],
    completion: 'When the travel problem is resolved.',
    feedbackTemplate: 'Clarity: ..\nVocabulary: ..\nNext step: ..',
  ),
  RoleplayScenario(
    id: 'restaurant',
    title: 'Restaurant & everyday',
    objective: 'Order, ask prices, make small talk.',
    difficulty: 'easy',
    aiRole: 'Waiter and friendly stranger.',
    context: 'Ordering dinner and chatting.',
    boundaries: ['Everyday language'],
    criteria: ['politeness', 'clarity'],
    completion: 'When the order is placed.',
    feedbackTemplate: 'Politeness: ..\nClarity: ..\nNext step: ..',
  ),
  RoleplayScenario(
    id: 'social',
    title: 'Social conversation',
    objective: 'Meet new people and keep a natural chat going.',
    difficulty: 'easy',
    aiRole: 'Friendly peer at a college event.',
    context: 'First day at a club meeting.',
    boundaries: ['Casual, kind tone'],
    criteria: ['naturalness', 'questions', 'vocabulary'],
    completion: 'After 6 exchanges.',
    feedbackTemplate: 'Naturalness: ..\nNext step: ..',
  ),
  RoleplayScenario(
    id: 'ielts-speaking',
    title: 'IELTS-style speaking',
    objective: 'Practice Part 1-3 style answers with timing.',
    difficulty: 'hard',
    aiRole: 'IELTS examiner.',
    context: 'Three-part practice: intro, cue card, discussion.',
    boundaries: [
      'One question at a time',
      'Practice estimate only — never a real band score'
    ],
    criteria: [
      'fluency',
      'lexical range',
      'grammar range',
      'pronunciation effort'
    ],
    completion: 'After all three parts.',
    feedbackTemplate:
        'Fluency: ..\nVocabulary: ..\nGrammar: ..\nPractice estimate (not a band score): ..',
  ),
  RoleplayScenario(
    id: 'workplace-chat',
    title: 'Workplace conversation',
    objective: 'Small talk and requests with colleagues.',
    difficulty: 'easy',
    aiRole: 'Friendly colleague.',
    context: 'Coffee break and a small favour.',
    boundaries: ['Professional but warm'],
    criteria: ['politeness', 'clarity'],
    completion: 'After 5 exchanges.',
    feedbackTemplate: 'Tone: ..\nNext step: ..',
  ),
];

/// Kinds of everyday language Lyra can teach as a voice practice.
const wordLabKinds = <({String title, String detail})>[
  (title: 'Gen Z slang', detail: 'current youth slang'),
  (
    title: 'Internet expressions',
    detail: 'words and abbreviations used online'
  ),
  (title: 'Idioms', detail: 'common idioms'),
  (title: 'Phrasal verbs', detail: 'phrasal verbs or fixed verb phrases'),
  (title: 'Everyday phrases', detail: 'phrases for shops, travel and friends'),
  (title: 'Professional words', detail: 'workplace vocabulary'),
  (title: 'Interview words', detail: 'vocabulary for job interviews'),
  (
    title: 'Formal and informal',
    detail: 'pairs that say the same thing formally and informally'
  ),
];

String wordLabPrompt(String title, String language, LearnerProfile p) {
  final kind = wordLabKinds.firstWhere((k) => k.title == title);
  return 'Teach me ${kind.detail} in $language, one expression at a time, at '
      'level ${cefrLabel(p.estimatedLevel)}. For each one, say what it means, give one '
      'natural example, describe its tone, and say when it fits and when to avoid '
      'it. Then ask me to use it in a sentence and wait. React to my sentence '
      'before the next expression. Add each expression to the vocab notes. '
      'Say so if a slang term is dated or could offend.';
}

/// Turns today's mission into a guided voice session.
String missionPrompt(List<MissionStep> steps) =>
    'Guide me through this practice session, one step at a time. Finish a step '
    'before starting the next, and keep it conversational:\n'
    '${[
      for (final (i, s) in steps.indexed) '${i + 1}. ${s.title}: ${s.detail}'
    ].join('\n')}';

String scenarioPrompt(RoleplayScenario s, LearnerProfile p, String extra) {
  final x = extra.trim().isEmpty ? '' : '\nLearner context: ${extra.trim()}';
  return 'Roleplay "${s.title}". You are: ${s.aiRole} Context: ${s.context} '
      'Objective: ${s.objective} Learner level: ${cefrLabel(p.estimatedLevel)}. '
      'React to the user\'s actual answers with relevant follow-ups; never repeat '
      'a fixed script. Boundaries: ${s.boundaries.join('; ')}. '
      'End when: ${s.completion} Afterwards give feedback as: ${s.feedbackTemplate}$x';
}

/// Interview / presentation coach: builds an adaptive mock from role + JD.
String interviewPrompt({
  required String role,
  String jobDescription = '',
  String topic = '',
  String notes = '',
  required LearnerProfile profile,
}) {
  String clip(String s, int n) =>
      s.trim().length <= n ? s.trim() : '${s.trim().substring(0, n)}…';
  final jd = jobDescription.trim().isEmpty
      ? ''
      : '\nJob description (validate, max 2000 chars): ${clip(jobDescription, 2000)}';
  final tp = topic.trim().isEmpty ? '' : '\nTopic: ${clip(topic, 500)}';
  final nt =
      notes.trim().isEmpty ? '' : '\nLearner notes: ${clip(notes, 1000)}';
  return 'Adaptive mock interview for role "${clip(role, 200)}". '
      'Ask one relevant question at a time, follow up on the actual answer, '
      'then analyse clarity, conciseness and structure and suggest more '
      'professional phrasing without changing the intended meaning. '
      'Level ${cefrLabel(profile.estimatedLevel)}, style ${profile.feedbackStyle.name}.$jd$tp$nt';
}

// --- Story mode: deterministic branching, resumable state ---

class StoryNode {
  final String id;
  final String scene;
  final List<String> choices; // learner picks or speaks freely
  final Map<String, String> next; // choice index -> node id
  const StoryNode(
      {required this.id,
      required this.scene,
      this.choices = const [],
      this.next = const {}});
}

class Story {
  final String id;
  final String title;
  final String objective;
  final Map<String, StoryNode> nodes;
  final String start;
  const Story(
      {required this.id,
      required this.title,
      required this.objective,
      required this.nodes,
      required this.start});
}

const List<Story> stories = [
  Story(
    id: 'airport',
    title: 'Missed connection',
    objective: 'Resolve a travel problem politely.',
    start: 'gate',
    nodes: {
      'gate': StoryNode(
          id: 'gate',
          scene:
              'Your flight is delayed and the gate changed. Ask the desk what to do.',
          choices: ['Ask about the new gate', 'Ask for a meal voucher'],
          next: {'0': 'desk', '1': 'desk'}),
      'desk': StoryNode(
          id: 'desk',
          scene:
              'The agent offers a later flight or a hotel. Choose and confirm details.',
          choices: [
            'Take the later flight',
            'Take the hotel and morning flight'
          ],
          next: {
            '0': 'end',
            '1': 'end'
          }),
      'end': StoryNode(
          id: 'end',
          scene: 'You confirmed your plan. Summarise it in two sentences.'),
    },
  ),
  Story(
    id: 'college-event',
    title: 'College fest volunteer',
    objective: 'Join a team and agree on tasks.',
    start: 'stall',
    nodes: {
      'stall': StoryNode(
          id: 'stall',
          scene:
              'You want to volunteer at the fest stall. Introduce yourself and ask how to help.',
          choices: ['Offer decorations', 'Offer hosting'],
          next: {'0': 'team', '1': 'team'}),
      'team': StoryNode(
          id: 'team',
          scene:
              'The lead asks when you are free. Propose two slots and confirm one.',
          choices: ['Mornings', 'Evenings'],
          next: {'0': 'end', '1': 'end'}),
      'end': StoryNode(
          id: 'end',
          scene: 'Confirm your task and thank the team in one line.'),
    },
  ),
  Story(
    id: 'workplace-task',
    title: 'First work task',
    objective: 'Clarify requirements and report back.',
    start: 'brief',
    nodes: {
      'brief': StoryNode(
          id: 'brief',
          scene:
              'Your manager gave a vague task. Ask two clarifying questions.',
          choices: ['Ask about the deadline', 'Ask about the format'],
          next: {'0': 'work', '1': 'work'}),
      'work': StoryNode(
          id: 'work',
          scene: 'You finished a draft. Give a 30-second status update.',
          choices: ['Report done', 'Report blocked'],
          next: {'0': 'end', '1': 'end'}),
      'end':
          StoryNode(id: 'end', scene: 'Agree the next step in one sentence.'),
    },
  ),
];

class StoryState {
  final String storyId;
  final String nodeId;
  final int steps;
  const StoryState(
      {required this.storyId, required this.nodeId, this.steps = 0});

  Story get story => stories.firstWhere((s) => s.id == storyId);
  StoryNode get node => story.nodes[nodeId]!;
  bool get isDone => nodeId == 'end';

  StoryState choose(int index) {
    final next = node.next['$index'] ??
        (node.next.values.isEmpty ? 'end' : node.next.values.first);
    return StoryState(storyId: storyId, nodeId: next, steps: steps + 1);
  }
}

// --- Daily missions: 5/10/15-minute sessions, reproducible for tests ---

class MissionStep {
  final String kind; // revision|vocab|warmup|lesson|chat|feedback
  final String title;
  final String detail;
  final int minutes;
  const MissionStep(this.kind, this.title, this.detail, this.minutes);
}

List<MissionStep> dailyMission({
  required LearnerProfile profile,
  required List<VocabEntry> due,
  String? seedKey,
}) {
  final minutes = profile.dailyGoalMinutes.clamp(5, 15);
  final steps = <MissionStep>[];
  final topWeak = profile.errorCounts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  if (topWeak.isNotEmpty) {
    steps.add(MissionStep('revision', 'Fix one old mistake',
        'Say two correct sentences for: ${topWeak.first.key}', 1));
  }
  if (due.isNotEmpty) {
    steps.add(MissionStep('vocab', 'Review ${due.length} word(s)',
        "Explain '${due.first.display}' aloud and use it in a sentence.", 2));
  }
  steps.add(const MissionStep('warmup', 'Speaking warm-up',
      'Talk for 1 minute: what did you do yesterday?', 1));
  final objective = LearningPlanner.nextObjective(profile);
  steps.add(MissionStep(
      'lesson',
      'Targeted lesson',
      'Practice: $objective at ${profile.difficulty} level.',
      minutes <= 5 ? 1 : 3));
  steps.add(MissionStep(
      'chat',
      'Natural conversation',
      'Free talk for ${minutes <= 5 ? 1 : 3} minute(s).',
      minutes <= 5 ? 1 : 3));
  steps.add(const MissionStep('feedback', 'Feedback summary',
      'Lyra summarises 2 strengths and 1 next step.', 1));
  void trimTo(int budget) {
    var total = steps.fold(0, (a, s) => a + s.minutes);
    while (total > budget && steps.length > 3) {
      var removed = false;
      for (var i = steps.length - 2; i >= 0; i--) {
        if (steps[i].kind == 'chat' && steps[i].minutes > 1) {
          steps[i] = MissionStep(steps[i].kind, steps[i].title, steps[i].detail,
              steps[i].minutes - 1);
          total -= 1;
          removed = true;
          break;
        }
      }
      if (!removed) break;
    }
  }

  trimTo(minutes);
  return steps;
}

// --- Offline bundle: cached lessons usable with no network ---

class OfflineLesson {
  final String id;
  final String title;
  final String body;
  final List<String> drills;
  const OfflineLesson(
      {required this.id,
      required this.title,
      required this.body,
      this.drills = const []});
}

const List<OfflineLesson> offlineBundle = [
  OfflineLesson(
    id: 'present-simple',
    title: 'Present simple in 3 minutes',
    body:
        'I/you/we/they + base verb. He/she/it + verb-s. Example: She works in Pune.',
    drills: [
      'Say three true sentences with "usually".',
      'Fix: "He go to college."'
    ],
  ),
  OfflineLesson(
    id: 'past-didnt',
    title: "Didn't + base verb",
    body: "After didn't, use the base verb: I didn't go, not I didn't went.",
    drills: [
      'Say: "I didn\'t watch TV yesterday."',
      'Fix: "They didn\'t played."'
    ],
  ),
  OfflineLesson(
    id: 'interested-in',
    title: 'Interested in + -ing',
    body: 'Say "interested in learning", not "interested to learn".',
    drills: [
      'Say what you are interested in learning.',
      'Use "keen to" in one sentence.'
    ],
  ),
  OfflineLesson(
    id: 'interview-intro',
    title: '30-second self-introduction',
    body: 'Name, study/work, one strength, one goal. Keep it under 30 seconds.',
    drills: [
      'Record yourself once, then repeat slower.',
      'Replace one casual word with a professional one.'
    ],
  ),
];

OfflineLesson? offlineLessonById(String id) {
  for (final l in offlineBundle) {
    if (l.id == id) return l;
  }
  return null;
}

/// Coordinator: fold one finished conversation into durable learning state.
/// Deterministic and bounded — counts one error per correction, measures how
/// much was said, and passes on only the words Lyra actually taught (never
/// random words from a reply). Returns the updated profile; vocab inserts
/// happen via [onVocab].
LearnerProfile observeConversation(
  LearnerProfile profile,
  List<Map<String, String>> messages, {
  required String today,
  void Function(VocabEntry)? onVocab,
  bool judgeLevel = false,
  String language = 'en',
  bool keepFacts = true,
}) {
  var p = LearningPlanner.recordPracticeDay(profile, today);
  var corrections = 0;
  for (final m in messages) {
    if (m['role'] != 'assistant') continue;
    final c = correctionOf(m);
    // Better ways to say a correct sentence are not mistakes.
    if (c != null && changesWording(c)) {
      corrections++;
      // Bounded per conversation, so one long call cannot swamp the profile.
      if (corrections <= 5) p = LearningPlanner.recordError(p, c.category);
    }
  }
  final said = [
    for (final m in messages)
      if (m['role'] == 'user') m['content'] ?? ''
  ];
  p = LearningPlanner.recordSpeech(
      p,
      PracticeSample(today,
          turns: said.length,
          words: said.fold(0, (n, t) => n + countWords(t)),
          errors: corrections),
      judgeLevel: judgeLevel);
  if (keepFacts) {
    p = p.copyWith(facts: mergeFacts(p.facts, messages.expand(factsOf)));
  }
  if (onVocab != null) {
    for (final v in messages.expand(vocabOf).take(10)) {
      onVocab(VocabEntry(
          term: normalizeTerm(v.term),
          display: v.term,
          meaning: v.meaning,
          example: v.example,
          pronunciation: v.pronunciation,
          tone: v.tone,
          usage: v.usage,
          language: language,
          context: 'From conversation'));
    }
  }
  return LearningPlanner.maybePromote(p);
}
