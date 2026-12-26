import 'package:flutter/foundation.dart';

/// Windows rounds and shadows a popup's corners itself; on a Mac the window
/// is clear and the plate brings its own.
bool get popupOnWindows => defaultTargetPlatform == TargetPlatform.windows;

/// The space between the plate's edge and what it holds.
const double kPopupPad = 18;
