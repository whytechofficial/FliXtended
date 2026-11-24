class Profile {
  Profile({required this.index});
  final int index;
}

class ProfileImages {
  List<Profile> profile() {
    List<Profile> profileImages = [];
    // Beta90 item 3: Indian-cinema actor DPs come first (we are an
    // Indian app), then everything else. Indian set: 157-164 (Indian
    // greats added in beta87: Mammootty, Mohanlal, Rajinikanth, Kamal
    // Haasan, Shah Rukh Khan, Chiranjeevi, Allu Arjun, Vijay) and
    // 173-217 (Indian-cinema character avatars added in beta89).
    // Remaining indices (0-156: original cartoons incl. the gold-F
    // logo at 144, Avengers/DC at 145-156; 165-172: deity avatars
    // from beta88) follow in ascending order. Every index 0-217
    // appears exactly once.
    for (int i = 157; i <= 164; i++) {
      profileImages.add(Profile(index: i));
    }
    for (int i = 173; i <= 217; i++) {
      profileImages.add(Profile(index: i));
    }
    for (int i = 0; i <= 217; i++) {
      if ((i < 157 || i > 164) && i < 173) {
        profileImages.add(Profile(index: i));
      }
    }
    return profileImages;
  }
}
