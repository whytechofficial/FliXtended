class Profile {
  Profile({required this.index});
  final int index;
}

class ProfileImages {
  List<Profile> profile() {
    List<Profile> profileImages = [];
    // 0-144: the original cartoon stills (144 is now the new gold-F logo
    // avatar); 145-164: Avengers, DC and Indian-cinema character avatars
    // added in beta87; 165-172: deity avatars added in beta88.
    for (int i = 0; i <= 172; i++) {
      profileImages.add(Profile(index: i));
    }
    return profileImages;
  }
}
