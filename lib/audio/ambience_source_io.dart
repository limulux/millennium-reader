import 'package:audioplayers/audioplayers.dart';

import 'custom_ambience.dart';

Source ambienceSourceFor(CustomAmbience ambience) =>
    DeviceFileSource(ambience.path!);
