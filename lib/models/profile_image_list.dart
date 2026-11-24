class Profile {
  Profile({required this.index});
  final int index;
}

class ProfileImages {
  List<Profile> profile() {
    List<Profile> profileImages = [];
    // 0-144: the original cartoon stills (144 is now the new gold-F logo
    // avatar); 145-164: Avengers, DC and Indian-cinema character avatars
    // added in beta87; 165-172: deity avatars added in beta88; 173-217:
    // Indian-cinema character avatars added in beta89.
    for (int i = 0; i <= 217; i++) {
      profileImages.add(Profile(index: i));
    }
    return profileImages;
  }
}
