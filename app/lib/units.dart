/// Lengths: the event file and the venue model work in metres (SI, so the
/// geometry and the file format stay the same everywhere); the app shows
/// and takes feet.
library;

const metresPerFoot = 0.3048;

/// Metres to feet, for display.
double toFeet(double metres) => metres / metresPerFoot;

/// Feet typed by the user to metres, for the model.
double fromFeet(double feet) => feet * metresPerFoot;

/// The unit label shown next to lengths.
const lengthUnit = 'ft';
