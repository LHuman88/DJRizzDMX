import '../engine/commands.dart';
import 'library.dart';
import 'profile.dart';

enum PatchIssueKind {
  unknownFixture,
  unknownMode,
  badUniverse,
  addressOutOfRange,
  pastEndOfUniverse,
  overlap,
  duplicateId,
}

/// Something wrong with one fixture in a patch the user is editing.
class PatchIssue {
  const PatchIssue(this.fixtureId, this.kind, this.message,
      {this.otherIds = const []});

  final String fixtureId;
  final PatchIssueKind kind;
  final String message;

  /// For overlaps: the fixtures this one collides with.
  final List<String> otherIds;

  @override
  String toString() => message;
}

/// Checks a patch before it is sent to the engine: every fixture known, its
/// mode known, its universe in range, all of its channels inside 1–512, and
/// no two fixtures sharing a channel.
///
/// Unlike [Patch], this never throws, so a patch screen can show every
/// problem at once while the user edits.
class PatchValidator {
  PatchValidator(this.library, {this.universes = const [1, 2]});

  final FixtureLibrary library;
  final List<int> universes;

  /// The mode a patch entry refers to, or null if the fixture or mode is
  /// unknown.
  FixtureMode? modeOf(FixturePatchEntry e) {
    final profile = library.tryGet(e.profileKey);
    if (profile == null) return null;
    for (final m in profile.modes) {
      if (m.shortName == e.mode || m.name == e.mode) return m;
    }
    return null;
  }

  /// Channel count of [e]'s mode, or null if unknown.
  int? channelCount(FixturePatchEntry e) => modeOf(e)?.channelCount;

  /// The last DMX address [e] uses, or null if its mode is unknown.
  int? lastAddress(FixturePatchEntry e) {
    final n = channelCount(e);
    return n == null ? null : e.address + n - 1;
  }

  List<PatchIssue> validate(List<FixturePatchEntry> entries) {
    final issues = <PatchIssue>[];
    final ids = <String>{};
    for (final e in entries) {
      if (!ids.add(e.id)) {
        issues.add(PatchIssue(e.id, PatchIssueKind.duplicateId,
            'Fixture id "${e.id}" is used twice'));
      }
      final profile = library.tryGet(e.profileKey);
      if (profile == null) {
        issues.add(PatchIssue(e.id, PatchIssueKind.unknownFixture,
            '${e.label}: unknown fixture type "${e.profileKey}"'));
        continue;
      }
      final mode = modeOf(e);
      if (mode == null) {
        issues.add(PatchIssue(
            e.id,
            PatchIssueKind.unknownMode,
            '${e.label}: ${profile.displayName} has no mode "${e.mode}" '
            '(has ${profile.modes.map((m) => m.shortName).join(', ')})'));
        continue;
      }
      if (!universes.contains(e.universe)) {
        issues.add(PatchIssue(
            e.id,
            PatchIssueKind.badUniverse,
            '${e.label}: universe ${e.universe} is not available '
            '(use ${universes.join(' or ')})'));
      }
      if (e.address < 1 || e.address > 512) {
        issues.add(PatchIssue(e.id, PatchIssueKind.addressOutOfRange,
            '${e.label}: start address must be 1–512'));
        continue;
      }
      final last = e.address + mode.channelCount - 1;
      if (last > 512) {
        issues.add(PatchIssue(
            e.id,
            PatchIssueKind.pastEndOfUniverse,
            '${e.label}: ${mode.channelCount} channels from ${e.address} '
            'end at $last, past 512. Highest start address for this mode '
            'is ${512 - mode.channelCount + 1}'));
      }
    }

    // Overlaps, reported on both fixtures.
    for (var i = 0; i < entries.length; i++) {
      final a = entries[i];
      final aLast = lastAddress(a);
      if (aLast == null) continue;
      final others = <FixturePatchEntry>[];
      for (var j = 0; j < entries.length; j++) {
        if (i == j) continue;
        final b = entries[j];
        final bLast = lastAddress(b);
        if (bLast == null || a.universe != b.universe) continue;
        if (a.address <= bLast && b.address <= aLast) others.add(b);
      }
      if (others.isNotEmpty) {
        issues.add(PatchIssue(
          a.id,
          PatchIssueKind.overlap,
          '${a.label} (U${a.universe} ${a.address}–$aLast) overlaps '
          '${others.map((o) => '${o.label} (${o.address}–${lastAddress(o)})').join(', ')}',
          otherIds: [for (final o in others) o.id],
        ));
      }
    }
    return issues;
  }

  /// The lowest start address in [universe] where [channelCount] channels
  /// fit without touching any fixture in [entries] other than [excludeId].
  /// Null if the universe has no gap big enough.
  int? nextFreeAddress(
    List<FixturePatchEntry> entries,
    int universe,
    int channelCount, {
    String? excludeId,
  }) {
    final used = <(int, int)>[
      for (final e in entries)
        if (e.id != excludeId && e.universe == universe)
          if (lastAddress(e) case final last?) (e.address, last),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    var candidate = 1;
    for (final (start, last) in used) {
      if (candidate + channelCount - 1 < start) break;
      if (last + 1 > candidate) candidate = last + 1;
    }
    return candidate + channelCount - 1 <= 512 ? candidate : null;
  }
}
