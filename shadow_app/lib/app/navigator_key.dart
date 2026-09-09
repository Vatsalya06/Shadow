import 'package:flutter/material.dart';

/// Root navigator key so background callbacks (notification taps, fake-call
/// scheduler) can push routes from outside the widget tree.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();