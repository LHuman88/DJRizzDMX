import 'package:dmx_engine/dmx_engine.dart';
import 'package:material_ui/material_ui.dart';

import '../busk/busk_controller.dart';
import '../settings/app_settings.dart';

/// The AI special effect generator: the operator describes an effect,
/// Claude writes it, the operator tests it live on the selected fixtures,
/// refines it ("slower", "add a colour change on the 1") as often as
/// needed, then saves it under a name. Saved effects get a pad on the busk
/// screen.
class SpecialEffectStudio extends ChangeNotifier {
  SpecialEffectStudio({
    required this.busk,
    required this.settings,
    SpecialEffectDesigner Function(String apiKey, String effort)? designer,
    SpecialEffect? editing,
  }) : _makeDesigner =
           designer ??
           ((key, effort) =>
               SpecialEffectDesigner(apiKey: key, effort: effort)),
       draft = editing;

  final BuskController busk;
  final AppSettings settings;
  final SpecialEffectDesigner Function(String apiKey, String effort)
  _makeDesigner;

  /// The effect as it stands (null before the first design).
  SpecialEffect? draft;

  /// Earlier versions, newest last, for Undo.
  final List<SpecialEffect> history = [];

  bool busy = false;
  String? error;

  /// True while the draft is running on the rig for testing.
  bool testing = false;

  static const testId = 'studio-test';

  bool get hasKey => settings.effectiveClaudeKey.isNotEmpty;

  /// The fixtures it runs on (the busk selection), described for Claude.
  List<Map<String, dynamic>> _fixtures() {
    final rig = busk.rig;
    return [
      for (final id in busk.selectedFixtures)
        if (rig.entry(id) case final e?)
          () {
            final slots = rig.modeOf(e).slots;
            bool has(ChannelRole r) =>
                slots.any((s) => s != null && s.channel.role == r);
            return {
              'label': e.label,
              'model': rig.profileOf(e).displayName,
              'moves': has(ChannelRole.pan),
              'colour': has(ChannelRole.colorIntensity)
                  ? 'mixes any colour'
                  : has(ChannelRole.colorWheel)
                  ? 'colour wheel (snaps to the nearest slot)'
                  : 'none',
            };
          }(),
    ];
  }

  /// Asks Claude for a new effect from [description].
  Future<void> generate(String description) => _ask(
    SpecialEffectRequest(
      description: description.trim(),
      fixtures: _fixtures(),
      bpm: busk.bpm,
    ),
  );

  /// Asks Claude to change the draft as [feedback] says.
  Future<void> refine(String feedback) {
    final d = draft;
    if (d == null) return generate(feedback);
    return _ask(
      SpecialEffectRequest(
        description: d.description,
        fixtures: _fixtures(),
        bpm: busk.bpm,
        current: d,
        feedback: feedback.trim(),
      ),
    );
  }

  Future<void> _ask(SpecialEffectRequest r) async {
    if (busy) return;
    final key = settings.effectiveClaudeKey;
    if (key.isEmpty) {
      error = 'Add your Claude API key on the Patch page first';
      notifyListeners();
      return;
    }
    if (r.description.isEmpty && r.feedback.isEmpty) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final made = await _makeDesigner(key, settings.claudeEffort).design(r);
      final prev = draft;
      if (prev != null) history.add(prev);
      draft = made.copyWith(
        // A refined saved effect keeps its id and name.
        id: prev?.id ?? '',
        name: prev != null && prev.id.isNotEmpty ? prev.name : made.name,
      );
      if (testing) test();
    } on BuskDesignException catch (e) {
      error = e.message;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Back to the version before the last design.
  void undo() {
    if (history.isEmpty) return;
    draft = history.removeLast();
    if (testing) test();
    notifyListeners();
  }

  /// Runs the draft on the busk selection.
  void test() {
    final d = draft;
    if (d == null) return;
    testing = busk.startSpecial(d.copyWith(id: testId));
    if (!testing) error = 'Select a group on the busk screen to test on';
    notifyListeners();
  }

  void stopTest() {
    busk.stopSpecial(testId);
    testing = false;
    notifyListeners();
  }

  /// Saves the draft in the event under [name]; returns the saved effect.
  SpecialEffect? save(String name) {
    final d = draft;
    if (d == null) return null;
    final n = name.trim().isEmpty ? d.name : name.trim();
    final saved = busk.rig.saveSpecialEffect(d.copyWith(name: n));
    draft = saved;
    notifyListeners();
    return saved;
  }

  @override
  void dispose() {
    if (testing) busk.stopSpecial(testId);
    super.dispose();
  }
}
