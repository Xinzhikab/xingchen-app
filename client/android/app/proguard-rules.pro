# Media3 supplies the other extension constructor rules in its consumer file.
# Keep JNI entry points and the native output-buffer callback by their original names.
-keep class androidx.media3.decoder.ffmpeg.FfmpegAudioRenderer { *; }
-keep class androidx.media3.decoder.ffmpeg.FfmpegLibrary { *; }
-keep class androidx.media3.decoder.ffmpeg.FfmpegAudioDecoder { *; }
-keepnames class androidx.media3.decoder.SimpleDecoderOutputBuffer
