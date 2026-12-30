/// Placeholder package for the Linux implementation of `audioplayers`.
///
/// deer deliberately does not call `audioplayers` on Linux; voice message
/// playback is handled by `lib/services/nearby_voice_linux.dart` using a
/// system player discovered at runtime. Keeping this package free of native
/// GStreamer linkage allows Linux builds without `libgstreamer1.0-dev`.
library;
