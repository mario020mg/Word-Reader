# The ML Kit text-recognition plugin references the Chinese / Devanagari / Japanese /
# Korean recognizers, which this app doesn't bundle (Latin script only).
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
