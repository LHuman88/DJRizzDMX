/// Helpers for calibrating focus in a venue.
abstract final class FocusCalibration {
  /// True for aim points on the wall behind the DJ: a beam aimed there
  /// points at the booth, so they are never offered for focusing.
  static bool isBackWall(String aimPointId) =>
      aimPointId == 'wall-back' ||
      aimPointId == 'corner-bl' ||
      aimPointId == 'corner-br';
}
