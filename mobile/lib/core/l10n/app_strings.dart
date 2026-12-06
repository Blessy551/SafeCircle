enum AppLanguage { en, hi, te }

class AppStrings {
  final AppLanguage language;

  const AppStrings(this.language);

  String get appName => 'SafeCircle';
  String get homeSubtitle => 'Ready when you are. Choose who follows your trip.';
  String get sosSent => 'Your circle has been told. Stay where you are if it is safe.';
  String get checkinPrompt => 'Did you reach safely?';
  String get offlineSos =>
      'No internet. Your alert will send as soon as you are back online. A message to your circle is ready to send.';

  String get navHome => 'Home';
  String get navCircle => 'Circle';
  String get navPlaces => 'Places';
  String get navSettings => 'Settings';

  String get startTrip => 'Start trip';
  String get fakeCall => 'Fake call';
  String get findSafePlaces => 'Find safe places';
  String get myCircle => 'My circle';
  String get sosLabel => 'SOS';
  String get markArrivedSafe => "I've arrived";
  String get shareLinks => 'Share links';
  String get hoursNotListed => 'Hours not listed';
  String get navigate => 'Navigate';

  String get checkinYes => "I'm safe";
  String get checkinNotYet => 'Need more time';
  String get checkinHelp => 'I need help';

  String get noActiveTrip => 'No active trip. Start one above.';

  String get quietSos => 'Quiet SOS';
  String get cancel => 'Cancel';

  static String languageLabel(AppLanguage lang) {
    switch (lang) {
      case AppLanguage.en:
        return 'English';
      case AppLanguage.hi:
        return 'Hindi';
      case AppLanguage.te:
        return 'Telugu';
    }
  }
}
