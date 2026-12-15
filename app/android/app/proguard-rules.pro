# Extra rules for the release build's code shrinker (R8). Flutter adds this file by itself.

# ML Kit (the QR scanner) and Firebase find their parts through "registrar" classes that are
# listed in AndroidManifest.xml and created by reflection:
#   Class.forName(name).getDeclaredConstructor().newInstance()
# Nothing calls those constructors directly, so R8 removed them. ML Kit then had no barcode
# scanner and the Scan QR tab failed with
#   "Attempt to invoke virtual method 'pk2 jk2.a(cb)' on a null object reference"
# (jk2 = com.google.mlkit.vision.barcode.internal.zzg, read from build/.../mapping.txt).
# Found on a real phone on 2026-12-16.
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
