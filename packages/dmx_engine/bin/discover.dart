// Lists Art-Net nodes on the network (ArtPoll).
//
//   dart run dmx_engine:discover [broadcast-address]
import 'package:dmx_engine/dmx_engine.dart';

Future<void> main(List<String> args) async {
  final target = args.isEmpty ? '255.255.255.255' : args.first;
  print('Polling $target ...');
  final nodes = await ArtNetDiscovery.poll(target: target);
  if (nodes.isEmpty) print('No Art-Net nodes answered.');
  for (final n in nodes) {
    print('$n  [${n.longName}]  MAC ${n.mac}');
  }
}
