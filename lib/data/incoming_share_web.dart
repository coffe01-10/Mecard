import 'dart:async';

import 'incoming_share.dart';

Stream<IncomingSharePayload> get incomingShareStream =>
    const Stream<IncomingSharePayload>.empty();

Future<IncomingSharePayload?> takeInitialShare() async => null;
