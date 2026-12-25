# Plugin consumer rules and Flutter's bundled rules preserve the classes used
# by this app. Avoid retaining unused Play delivery code from the embedding.

# Room 2.6.1 keeps RoomDatabase subclasses without their no-arg constructors,
# which R8 removes in full mode (including WorkManager's WorkDatabase_Impl).
-keep class * extends androidx.room.RoomDatabase {
    <init>();
}
