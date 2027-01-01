import 'package:flutter/foundation.dart';
import 'package:xingchen/room.dart';

/// Library metadata fakes have no active network room.
mixin LibraryNetworkBinding {
  final signedIn = ValueNotifier(false);
  final room = ValueNotifier<Room?>(null);
  final recovering = ValueNotifier(false);
  final networkGroupsRevision = ValueNotifier(0);
}
