import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('en')];

  /// No description provided for @more.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get more;

  /// No description provided for @incognito.
  ///
  /// In en, this message translates to:
  /// **'Incognito'**
  String get incognito;

  /// No description provided for @onReadingIsntSavedToHistory.
  ///
  /// In en, this message translates to:
  /// **'On · History is paused'**
  String get onReadingIsntSavedToHistory;

  /// No description provided for @readingWontBeSavedToHistory.
  ///
  /// In en, this message translates to:
  /// **'Pause reading history'**
  String get readingWontBeSavedToHistory;

  /// No description provided for @yourReading.
  ///
  /// In en, this message translates to:
  /// **'Your Reading'**
  String get yourReading;

  /// No description provided for @downloads.
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get downloads;

  /// No description provided for @notesHighlights.
  ///
  /// In en, this message translates to:
  /// **'Notes & Highlights'**
  String get notesHighlights;

  /// No description provided for @libraryData.
  ///
  /// In en, this message translates to:
  /// **'Library & Data'**
  String get libraryData;

  /// No description provided for @extensions.
  ///
  /// In en, this message translates to:
  /// **'Extensions'**
  String get extensions;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @general.
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get general;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @english.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get english;

  /// No description provided for @library.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get library;

  /// No description provided for @updates.
  ///
  /// In en, this message translates to:
  /// **'Updates'**
  String get updates;

  /// No description provided for @wiFiOnly.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi only'**
  String get wiFiOnly;

  /// No description provided for @anyNetwork.
  ///
  /// In en, this message translates to:
  /// **'Any network'**
  String get anyNetwork;

  /// No description provided for @notifications.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get notifications;

  /// No description provided for @off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get off;

  /// No description provided for @hiddenShelf.
  ///
  /// In en, this message translates to:
  /// **'Hidden Shelf'**
  String get hiddenShelf;

  /// No description provided for @locked.
  ///
  /// In en, this message translates to:
  /// **'Locked'**
  String get locked;

  /// No description provided for @readingListening.
  ///
  /// In en, this message translates to:
  /// **'Reading & Listening'**
  String get readingListening;

  /// No description provided for @reader.
  ///
  /// In en, this message translates to:
  /// **'Reader'**
  String get reader;

  /// No description provided for @voice.
  ///
  /// In en, this message translates to:
  /// **'Voice'**
  String get voice;

  /// No description provided for @system.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get system;

  /// No description provided for @services.
  ///
  /// In en, this message translates to:
  /// **'Services'**
  String get services;

  /// No description provided for @tracking.
  ///
  /// In en, this message translates to:
  /// **'Tracking'**
  String get tracking;

  /// No description provided for @aiHelpers.
  ///
  /// In en, this message translates to:
  /// **'AI Features'**
  String get aiHelpers;

  /// No description provided for @aiProviders.
  ///
  /// In en, this message translates to:
  /// **'AI Providers'**
  String get aiProviders;

  /// No description provided for @privacy.
  ///
  /// In en, this message translates to:
  /// **'Privacy'**
  String get privacy;

  /// No description provided for @appLock.
  ///
  /// In en, this message translates to:
  /// **'App Lock'**
  String get appLock;

  /// No description provided for @eraseAllData.
  ///
  /// In en, this message translates to:
  /// **'Erase All Data'**
  String get eraseAllData;

  /// No description provided for @storage.
  ///
  /// In en, this message translates to:
  /// **'Storage'**
  String get storage;

  /// No description provided for @pagesSavedWhileBrowsingSourcesDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Clearing doesn’t remove downloaded chapters.'**
  String get pagesSavedWhileBrowsingSourcesDownloaded;

  /// No description provided for @booktale.
  ///
  /// In en, this message translates to:
  /// **'Booktale'**
  String get booktale;

  /// No description provided for @whatsNew.
  ///
  /// In en, this message translates to:
  /// **'What’s New'**
  String get whatsNew;

  /// No description provided for @appUpdates.
  ///
  /// In en, this message translates to:
  /// **'App Updates'**
  String get appUpdates;

  /// No description provided for @check.
  ///
  /// In en, this message translates to:
  /// **'Check'**
  String get check;

  /// No description provided for @community.
  ///
  /// In en, this message translates to:
  /// **'Community'**
  String get community;

  /// No description provided for @reportAProblem.
  ///
  /// In en, this message translates to:
  /// **'Report a Problem'**
  String get reportAProblem;

  /// No description provided for @openSourceLicenses.
  ///
  /// In en, this message translates to:
  /// **'Open-Source Licenses'**
  String get openSourceLicenses;

  /// No description provided for @freeAndOpenSourceMadeBy.
  ///
  /// In en, this message translates to:
  /// **'Free and open source. Made by readers, for readers.'**
  String get freeAndOpenSourceMadeBy;

  /// No description provided for @comingInALaterUpdate.
  ///
  /// In en, this message translates to:
  /// **'Coming in a later update.'**
  String get comingInALaterUpdate;

  /// No description provided for @leftRight.
  ///
  /// In en, this message translates to:
  /// **'Left · Right'**
  String get leftRight;

  /// No description provided for @reading.
  ///
  /// In en, this message translates to:
  /// **'Reading'**
  String get reading;

  /// No description provided for @keepScreenOn.
  ///
  /// In en, this message translates to:
  /// **'Keep Screen On'**
  String get keepScreenOn;

  /// No description provided for @volumeKeysTurnPages.
  ///
  /// In en, this message translates to:
  /// **'Volume Keys Turn Pages'**
  String get volumeKeysTurnPages;

  /// No description provided for @tapZones.
  ///
  /// In en, this message translates to:
  /// **'Tap Zones'**
  String get tapZones;

  /// No description provided for @whileReading.
  ///
  /// In en, this message translates to:
  /// **'While Reading'**
  String get whileReading;

  /// No description provided for @showProgress.
  ///
  /// In en, this message translates to:
  /// **'Show Progress'**
  String get showProgress;

  /// No description provided for @hideStatusBar.
  ///
  /// In en, this message translates to:
  /// **'Hide Status Bar'**
  String get hideStatusBar;

  /// No description provided for @themeFontAndTextSizeAre.
  ///
  /// In en, this message translates to:
  /// **'Theme, font and size are in the reader, under ••• › Themes & Text.'**
  String get themeFontAndTextSizeAre;

  /// No description provided for @tellMeAbout.
  ///
  /// In en, this message translates to:
  /// **'Notify Me About'**
  String get tellMeAbout;

  /// No description provided for @newChapters.
  ///
  /// In en, this message translates to:
  /// **'New Chapters'**
  String get newChapters;

  /// No description provided for @groupedByNovel.
  ///
  /// In en, this message translates to:
  /// **'Grouped by novel'**
  String get groupedByNovel;

  /// No description provided for @finishedDownloads.
  ///
  /// In en, this message translates to:
  /// **'Finished Downloads'**
  String get finishedDownloads;

  /// No description provided for @updateProblems.
  ///
  /// In en, this message translates to:
  /// **'Update Problems'**
  String get updateProblems;

  /// No description provided for @whenASourceStopsWorking.
  ///
  /// In en, this message translates to:
  /// **'When a source stops working'**
  String get whenASourceStopsWorking;

  /// No description provided for @backupProblems.
  ///
  /// In en, this message translates to:
  /// **'Backup Problems'**
  String get backupProblems;

  /// No description provided for @readingReminder.
  ///
  /// In en, this message translates to:
  /// **'Reading Reminder'**
  String get readingReminder;

  /// No description provided for @onceADayAtTheTime.
  ///
  /// In en, this message translates to:
  /// **'Once a day'**
  String get onceADayAtTheTime;

  /// No description provided for @remindMeAt.
  ///
  /// In en, this message translates to:
  /// **'Remind Me At'**
  String get remindMeAt;

  /// No description provided for @quietHours.
  ///
  /// In en, this message translates to:
  /// **'Quiet Hours'**
  String get quietHours;

  /// No description provided for @noSoundsOrBannersDuringQuiet.
  ///
  /// In en, this message translates to:
  /// **'Notifications wait silently in Recent.'**
  String get noSoundsOrBannersDuringQuiet;

  /// No description provided for @quietHours2.
  ///
  /// In en, this message translates to:
  /// **'Quiet Hours'**
  String get quietHours2;

  /// No description provided for @from.
  ///
  /// In en, this message translates to:
  /// **'From'**
  String get from;

  /// No description provided for @until.
  ///
  /// In en, this message translates to:
  /// **'Until'**
  String get until;

  /// No description provided for @phoneStorage.
  ///
  /// In en, this message translates to:
  /// **'Device Storage'**
  String get phoneStorage;

  /// No description provided for @sdCard.
  ///
  /// In en, this message translates to:
  /// **'SD Card'**
  String get sdCard;

  /// No description provided for @noSdCardInThisPhone.
  ///
  /// In en, this message translates to:
  /// **'No SD card in this device'**
  String get noSdCardInThisPhone;

  /// No description provided for @couldntMoveDownloadsTheyreStillWhere.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t move downloads. They’re still where they were.'**
  String get couldntMoveDownloadsTheyreStillWhere;

  /// No description provided for @allNovels.
  ///
  /// In en, this message translates to:
  /// **'All Novels'**
  String get allNovels;

  /// No description provided for @downloadNewChapters.
  ///
  /// In en, this message translates to:
  /// **'Download New Chapters'**
  String get downloadNewChapters;

  /// No description provided for @shelves.
  ///
  /// In en, this message translates to:
  /// **'Shelves'**
  String get shelves;

  /// No description provided for @whileDownloading.
  ///
  /// In en, this message translates to:
  /// **'While Downloading'**
  String get whileDownloading;

  /// No description provided for @onlyOnWiFi.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi Only'**
  String get onlyOnWiFi;

  /// No description provided for @atTheSameTime.
  ///
  /// In en, this message translates to:
  /// **'At the Same Time'**
  String get atTheSameTime;

  /// No description provided for @afterReading.
  ///
  /// In en, this message translates to:
  /// **'After Reading'**
  String get afterReading;

  /// No description provided for @deleteReadChapters.
  ///
  /// In en, this message translates to:
  /// **'Delete Read Chapters'**
  String get deleteReadChapters;

  /// No description provided for @afterReading2.
  ///
  /// In en, this message translates to:
  /// **'After Reading'**
  String get afterReading2;

  /// No description provided for @never.
  ///
  /// In en, this message translates to:
  /// **'Never'**
  String get never;

  /// No description provided for @saveTo.
  ///
  /// In en, this message translates to:
  /// **'Save To'**
  String get saveTo;

  /// No description provided for @using.
  ///
  /// In en, this message translates to:
  /// **'Using'**
  String get using;

  /// No description provided for @paper.
  ///
  /// In en, this message translates to:
  /// **'Paper'**
  String get paper;

  /// No description provided for @midnight.
  ///
  /// In en, this message translates to:
  /// **'Midnight'**
  String get midnight;

  /// No description provided for @mist.
  ///
  /// In en, this message translates to:
  /// **'Mist'**
  String get mist;

  /// No description provided for @mistDark.
  ///
  /// In en, this message translates to:
  /// **'Mist Dark'**
  String get mistDark;

  /// No description provided for @sage.
  ///
  /// In en, this message translates to:
  /// **'Sage'**
  String get sage;

  /// No description provided for @sageDark.
  ///
  /// In en, this message translates to:
  /// **'Sage Dark'**
  String get sageDark;

  /// No description provided for @harbor.
  ///
  /// In en, this message translates to:
  /// **'Harbor'**
  String get harbor;

  /// No description provided for @harborDark.
  ///
  /// In en, this message translates to:
  /// **'Harbor Dark'**
  String get harborDark;

  /// No description provided for @light.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get light;

  /// No description provided for @dark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get dark;

  /// No description provided for @matchSystem.
  ///
  /// In en, this message translates to:
  /// **'Match System'**
  String get matchSystem;

  /// No description provided for @theme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get theme;

  /// No description provided for @appIcon.
  ///
  /// In en, this message translates to:
  /// **'App Icon'**
  String get appIcon;

  /// No description provided for @textSize.
  ///
  /// In en, this message translates to:
  /// **'Text Size'**
  String get textSize;

  /// No description provided for @reduceMotion.
  ///
  /// In en, this message translates to:
  /// **'Reduce Motion'**
  String get reduceMotion;

  /// No description provided for @haptics.
  ///
  /// In en, this message translates to:
  /// **'Haptics'**
  String get haptics;

  /// No description provided for @hapticsDetail.
  ///
  /// In en, this message translates to:
  /// **'A light tap when a swipe, drag or action lands'**
  String get hapticsDetail;

  /// No description provided for @pureBlackWhenDark.
  ///
  /// In en, this message translates to:
  /// **'Pure Black When Dark'**
  String get pureBlackWhenDark;

  /// No description provided for @savesBatteryOnOledScreens.
  ///
  /// In en, this message translates to:
  /// **'Saves battery on OLED screens'**
  String get savesBatteryOnOledScreens;

  /// No description provided for @eInkScreen.
  ///
  /// In en, this message translates to:
  /// **'E-ink Screen'**
  String get eInkScreen;

  /// No description provided for @blackAndWhitePageTurnsNo.
  ///
  /// In en, this message translates to:
  /// **'Black and white, page turns, no motion'**
  String get blackAndWhitePageTurnsNo;

  /// No description provided for @novelPage.
  ///
  /// In en, this message translates to:
  /// **'Novel Page'**
  String get novelPage;

  /// No description provided for @tintFromCover.
  ///
  /// In en, this message translates to:
  /// **'Tint from Cover'**
  String get tintFromCover;

  /// No description provided for @coloursEachNovelPageFromIts.
  ///
  /// In en, this message translates to:
  /// **'Colours each novel page from its cover'**
  String get coloursEachNovelPageFromIts;

  /// No description provided for @showSimilarTab.
  ///
  /// In en, this message translates to:
  /// **'Similar Tab'**
  String get showSimilarTab;

  /// No description provided for @similarNovelsUnderTheDescription.
  ///
  /// In en, this message translates to:
  /// **'Similar novels under the description'**
  String get similarNovelsUnderTheDescription;

  /// No description provided for @somethingWentWrongHere.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong here'**
  String get somethingWentWrongHere;

  /// No description provided for @yourLibraryFileWasDamagedAnd.
  ///
  /// In en, this message translates to:
  /// **'Your library file was damaged and has been set aside. Starting fresh.'**
  String get yourLibraryFileWasDamagedAnd;

  /// No description provided for @listen.
  ///
  /// In en, this message translates to:
  /// **'Listen'**
  String get listen;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @followsYourPhone.
  ///
  /// In en, this message translates to:
  /// **'Follows your device'**
  String get followsYourPhone;

  /// No description provided for @smaller.
  ///
  /// In en, this message translates to:
  /// **'Smaller'**
  String get smaller;

  /// No description provided for @larger.
  ///
  /// In en, this message translates to:
  /// **'Larger'**
  String get larger;

  /// No description provided for @largest.
  ///
  /// In en, this message translates to:
  /// **'Largest'**
  String get largest;

  /// No description provided for @recent.
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get recent;

  /// No description provided for @browse.
  ///
  /// In en, this message translates to:
  /// **'Browse'**
  String get browse;

  /// No description provided for @stopReadingAloud.
  ///
  /// In en, this message translates to:
  /// **'Stop Reading Aloud'**
  String get stopReadingAloud;

  /// No description provided for @search.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get search;

  /// No description provided for @tryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try Again'**
  String get tryAgain;

  /// No description provided for @description.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get description;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @name.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get name;

  /// No description provided for @notesAndHighlights.
  ///
  /// In en, this message translates to:
  /// **'Notes & Highlights'**
  String get notesAndHighlights;

  /// No description provided for @title.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get title;

  /// No description provided for @unread.
  ///
  /// In en, this message translates to:
  /// **'Unread'**
  String get unread;

  /// No description provided for @number.
  ///
  /// In en, this message translates to:
  /// **'Number'**
  String get number;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @share.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get share;

  /// No description provided for @removeFromLibrary.
  ///
  /// In en, this message translates to:
  /// **'Remove from Library'**
  String get removeFromLibrary;

  /// No description provided for @markedAsRead.
  ///
  /// In en, this message translates to:
  /// **'Marked as read'**
  String get markedAsRead;

  /// No description provided for @selectAll.
  ///
  /// In en, this message translates to:
  /// **'Select All'**
  String get selectAll;

  /// No description provided for @move.
  ///
  /// In en, this message translates to:
  /// **'Move'**
  String get move;

  /// No description provided for @tapToViewIllustrationFromThe.
  ///
  /// In en, this message translates to:
  /// **'Tap to view · illustration from the source'**
  String get tapToViewIllustrationFromThe;

  /// No description provided for @tapToView.
  ///
  /// In en, this message translates to:
  /// **'Tap to view'**
  String get tapToView;

  /// No description provided for @savedToPhotos.
  ///
  /// In en, this message translates to:
  /// **'Saved to Photos'**
  String get savedToPhotos;

  /// No description provided for @couldntSaveThePicture.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t save the picture'**
  String get couldntSaveThePicture;

  /// No description provided for @pinchToZoomSwipeDownTo.
  ///
  /// In en, this message translates to:
  /// **'Pinch to zoom · swipe down to close'**
  String get pinchToZoomSwipeDownTo;

  /// No description provided for @thisChapter.
  ///
  /// In en, this message translates to:
  /// **'This Chapter'**
  String get thisChapter;

  /// No description provided for @downloadedChapters.
  ///
  /// In en, this message translates to:
  /// **'Downloaded Chapters'**
  String get downloadedChapters;

  /// No description provided for @chapterTitle.
  ///
  /// In en, this message translates to:
  /// **'Chapter title'**
  String get chapterTitle;

  /// No description provided for @checkTheSpellingOrTryFewer.
  ///
  /// In en, this message translates to:
  /// **'Check the spelling, or try fewer words.'**
  String get checkTheSpellingOrTryFewer;

  /// No description provided for @tryDownloadedChaptersToSearchThe.
  ///
  /// In en, this message translates to:
  /// **'Try Downloaded Chapters to search the rest of the novel.'**
  String get tryDownloadedChaptersToSearchThe;

  /// No description provided for @searchDownloadedChapters.
  ///
  /// In en, this message translates to:
  /// **'Search Downloaded Chapters'**
  String get searchDownloadedChapters;

  /// No description provided for @startOfChapter.
  ///
  /// In en, this message translates to:
  /// **'Start of Chapter'**
  String get startOfChapter;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @voiceNoteDeleted.
  ///
  /// In en, this message translates to:
  /// **'Voice note deleted'**
  String get voiceNoteDeleted;

  /// No description provided for @scribbleDeleted.
  ///
  /// In en, this message translates to:
  /// **'Scribble deleted'**
  String get scribbleDeleted;

  /// No description provided for @highlightDeleted.
  ///
  /// In en, this message translates to:
  /// **'Highlight deleted'**
  String get highlightDeleted;

  /// No description provided for @swipeAcrossWordsToHighlightThem.
  ///
  /// In en, this message translates to:
  /// **'Swipe across words to highlight them or add a note.'**
  String get swipeAcrossWordsToHighlightThem;

  /// No description provided for @pageBookmarked.
  ///
  /// In en, this message translates to:
  /// **'Page bookmarked'**
  String get pageBookmarked;

  /// No description provided for @bookmarkRemoved.
  ///
  /// In en, this message translates to:
  /// **'Bookmark removed'**
  String get bookmarkRemoved;

  /// No description provided for @contents.
  ///
  /// In en, this message translates to:
  /// **'Contents'**
  String get contents;

  /// No description provided for @chapters.
  ///
  /// In en, this message translates to:
  /// **'Chapters'**
  String get chapters;

  /// No description provided for @bookmarks.
  ///
  /// In en, this message translates to:
  /// **'Bookmarks'**
  String get bookmarks;

  /// No description provided for @notes.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get notes;

  /// No description provided for @searchChapters.
  ///
  /// In en, this message translates to:
  /// **'Search Chapters'**
  String get searchChapters;

  /// No description provided for @chooseBookmarkPageInTheMore.
  ///
  /// In en, this message translates to:
  /// **'Choose Bookmark Page in the More menu to add one. Swipe left on a bookmark to delete it.'**
  String get chooseBookmarkPageInTheMore;

  /// No description provided for @previousChapter.
  ///
  /// In en, this message translates to:
  /// **'Previous Chapter'**
  String get previousChapter;

  /// No description provided for @stopListening.
  ///
  /// In en, this message translates to:
  /// **'Stop Listening'**
  String get stopListening;

  /// No description provided for @autoScroll.
  ///
  /// In en, this message translates to:
  /// **'Auto-Scroll'**
  String get autoScroll;

  /// No description provided for @nextChapter.
  ///
  /// In en, this message translates to:
  /// **'Next Chapter'**
  String get nextChapter;

  /// No description provided for @pausedTapToKeepScrolling.
  ///
  /// In en, this message translates to:
  /// **'Paused · tap ▶ to keep scrolling'**
  String get pausedTapToKeepScrolling;

  /// No description provided for @resume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get resume;

  /// No description provided for @pause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get pause;

  /// No description provided for @slower.
  ///
  /// In en, this message translates to:
  /// **'Slower'**
  String get slower;

  /// No description provided for @faster.
  ///
  /// In en, this message translates to:
  /// **'Faster'**
  String get faster;

  /// No description provided for @stopAutoScroll.
  ///
  /// In en, this message translates to:
  /// **'Stop Auto-Scroll'**
  String get stopAutoScroll;

  /// No description provided for @bookmarkPage.
  ///
  /// In en, this message translates to:
  /// **'Bookmark Page'**
  String get bookmarkPage;

  /// No description provided for @removeBookmark.
  ///
  /// In en, this message translates to:
  /// **'Remove Bookmark'**
  String get removeBookmark;

  /// No description provided for @searchInChapter.
  ///
  /// In en, this message translates to:
  /// **'Search in Chapter'**
  String get searchInChapter;

  /// No description provided for @findReplace.
  ///
  /// In en, this message translates to:
  /// **'Find & Replace'**
  String get findReplace;

  /// No description provided for @findReplaceAbout.
  ///
  /// In en, this message translates to:
  /// **'Fix a name or typo in every chapter of this novel'**
  String get findReplaceAbout;

  /// No description provided for @findReplaceEmpty.
  ///
  /// In en, this message translates to:
  /// **'No rules yet. Add one to change a word or name wherever it appears.'**
  String get findReplaceEmpty;

  /// No description provided for @findReplaceNote.
  ///
  /// In en, this message translates to:
  /// **'Matches exact text, including capital letters. The saved chapters aren’t changed, so deleting a rule brings the original back.'**
  String get findReplaceNote;

  /// No description provided for @addRule.
  ///
  /// In en, this message translates to:
  /// **'Add Rule'**
  String get addRule;

  /// No description provided for @editRule.
  ///
  /// In en, this message translates to:
  /// **'Edit Rule'**
  String get editRule;

  /// No description provided for @deleteRule.
  ///
  /// In en, this message translates to:
  /// **'Delete Rule'**
  String get deleteRule;

  /// No description provided for @ruleDeleted.
  ///
  /// In en, this message translates to:
  /// **'Rule deleted'**
  String get ruleDeleted;

  /// No description provided for @findLabel.
  ///
  /// In en, this message translates to:
  /// **'Find'**
  String get findLabel;

  /// No description provided for @replaceWithLabel.
  ///
  /// In en, this message translates to:
  /// **'Replace with'**
  String get replaceWithLabel;

  /// No description provided for @leaveEmptyToRemove.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to remove the text'**
  String get leaveEmptyToRemove;

  /// No description provided for @removedText.
  ///
  /// In en, this message translates to:
  /// **'Removed'**
  String get removedText;

  /// No description provided for @shareChapter.
  ///
  /// In en, this message translates to:
  /// **'Share Chapter'**
  String get shareChapter;

  /// No description provided for @reloadChapter.
  ///
  /// In en, this message translates to:
  /// **'Reload Chapter'**
  String get reloadChapter;

  /// No description provided for @openInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Open in Browser'**
  String get openInBrowser;

  /// No description provided for @themesText.
  ///
  /// In en, this message translates to:
  /// **'Themes & Text'**
  String get themesText;

  /// No description provided for @play.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get play;

  /// No description provided for @nowPlaying.
  ///
  /// In en, this message translates to:
  /// **'Now Playing'**
  String get nowPlaying;

  /// No description provided for @black.
  ///
  /// In en, this message translates to:
  /// **'Black'**
  String get black;

  /// No description provided for @note.
  ///
  /// In en, this message translates to:
  /// **'Note'**
  String get note;

  /// No description provided for @share2.
  ///
  /// In en, this message translates to:
  /// **'Share…'**
  String get share2;

  /// No description provided for @allChapters.
  ///
  /// In en, this message translates to:
  /// **'All Chapters'**
  String get allChapters;

  /// No description provided for @tapABlockToOpenIts.
  ///
  /// In en, this message translates to:
  /// **'Tap a block to open its chapters'**
  String get tapABlockToOpenIts;

  /// No description provided for @pinchOutOrTapAChapter.
  ///
  /// In en, this message translates to:
  /// **'Pinch out or tap a chapter to read'**
  String get pinchOutOrTapAChapter;

  /// No description provided for @allRead.
  ///
  /// In en, this message translates to:
  /// **'All read'**
  String get allRead;

  /// No description provided for @youreHere.
  ///
  /// In en, this message translates to:
  /// **'You’re here'**
  String get youreHere;

  /// No description provided for @bookmark.
  ///
  /// In en, this message translates to:
  /// **'Bookmark'**
  String get bookmark;

  /// No description provided for @notDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Not downloaded'**
  String get notDownloaded;

  /// No description provided for @read.
  ///
  /// In en, this message translates to:
  /// **'Read'**
  String get read;

  /// No description provided for @notDownloadedYetOpensFromThe.
  ///
  /// In en, this message translates to:
  /// **'Not downloaded yet — opens from the source.'**
  String get notDownloadedYetOpensFromThe;

  /// No description provided for @pinchToSeeEveryChapter.
  ///
  /// In en, this message translates to:
  /// **'Pinch to see every chapter'**
  String get pinchToSeeEveryChapter;

  /// No description provided for @gotIt.
  ///
  /// In en, this message translates to:
  /// **'Got It'**
  String get gotIt;

  /// No description provided for @youveReachedTheLastChapter.
  ///
  /// In en, this message translates to:
  /// **'You’ve reached the last chapter.'**
  String get youveReachedTheLastChapter;

  /// No description provided for @turnThePageToKeepReading.
  ///
  /// In en, this message translates to:
  /// **'Turn the page to keep reading'**
  String get turnThePageToKeepReading;

  /// No description provided for @previousPage.
  ///
  /// In en, this message translates to:
  /// **'Previous Page'**
  String get previousPage;

  /// No description provided for @showControls.
  ///
  /// In en, this message translates to:
  /// **'Show Controls'**
  String get showControls;

  /// No description provided for @nextPage.
  ///
  /// In en, this message translates to:
  /// **'Next Page'**
  String get nextPage;

  /// No description provided for @swipeAlsoTurnsPages.
  ///
  /// In en, this message translates to:
  /// **'Swipe also turns pages'**
  String get swipeAlsoTurnsPages;

  /// No description provided for @chapterPosition.
  ///
  /// In en, this message translates to:
  /// **'Chapter position'**
  String get chapterPosition;

  /// No description provided for @releaseToJump.
  ///
  /// In en, this message translates to:
  /// **'Release to jump'**
  String get releaseToJump;

  /// No description provided for @shareQuote.
  ///
  /// In en, this message translates to:
  /// **'Share Quote'**
  String get shareQuote;

  /// No description provided for @cream.
  ///
  /// In en, this message translates to:
  /// **'Cream'**
  String get cream;

  /// No description provided for @navy.
  ///
  /// In en, this message translates to:
  /// **'Navy'**
  String get navy;

  /// No description provided for @copyText.
  ///
  /// In en, this message translates to:
  /// **'Copy Text'**
  String get copyText;

  /// No description provided for @saveImage.
  ///
  /// In en, this message translates to:
  /// **'Save Image'**
  String get saveImage;

  /// No description provided for @couldntUpdate.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t update'**
  String get couldntUpdate;

  /// No description provided for @unpin.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get unpin;

  /// No description provided for @pin.
  ///
  /// In en, this message translates to:
  /// **'Pin'**
  String get pin;

  /// No description provided for @forYouOptions.
  ///
  /// In en, this message translates to:
  /// **'For You Options'**
  String get forYouOptions;

  /// No description provided for @forYou.
  ///
  /// In en, this message translates to:
  /// **'For You'**
  String get forYou;

  /// No description provided for @sources.
  ///
  /// In en, this message translates to:
  /// **'Sources'**
  String get sources;

  /// No description provided for @noSourcesYet.
  ///
  /// In en, this message translates to:
  /// **'No Sources Yet'**
  String get noSourcesYet;

  /// No description provided for @sourcesLoadNovelsFromWebsitesBooktale.
  ///
  /// In en, this message translates to:
  /// **'Sources load novels from websites. Booktale doesn’t host any novels.'**
  String get sourcesLoadNovelsFromWebsitesBooktale;

  /// No description provided for @findSources.
  ///
  /// In en, this message translates to:
  /// **'Find Sources'**
  String get findSources;

  /// No description provided for @pinned.
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get pinned;

  /// No description provided for @getMoreSources.
  ///
  /// In en, this message translates to:
  /// **'Get More Sources'**
  String get getMoreSources;

  /// No description provided for @sourcesAreExtensionsYouChooseTo.
  ///
  /// In en, this message translates to:
  /// **'Sources are extensions you choose to install. Booktale doesn’t host any novels.'**
  String get sourcesAreExtensionsYouChooseTo;

  /// No description provided for @lastUsedToday.
  ///
  /// In en, this message translates to:
  /// **'Last used today'**
  String get lastUsedToday;

  /// No description provided for @lastUsedYesterday.
  ///
  /// In en, this message translates to:
  /// **'Last used yesterday'**
  String get lastUsedYesterday;

  /// No description provided for @updateAvailable.
  ///
  /// In en, this message translates to:
  /// **'Update available'**
  String get updateAvailable;

  /// No description provided for @update.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get update;

  /// No description provided for @sortFilter.
  ///
  /// In en, this message translates to:
  /// **'Sort & Filter'**
  String get sortFilter;

  /// No description provided for @showAsGrid.
  ///
  /// In en, this message translates to:
  /// **'Show as Grid'**
  String get showAsGrid;

  /// No description provided for @showAsList.
  ///
  /// In en, this message translates to:
  /// **'Show as List'**
  String get showAsList;

  /// No description provided for @unpinSource.
  ///
  /// In en, this message translates to:
  /// **'Unpin Source'**
  String get unpinSource;

  /// No description provided for @pinSource.
  ///
  /// In en, this message translates to:
  /// **'Pin Source'**
  String get pinSource;

  /// No description provided for @signInAgain.
  ///
  /// In en, this message translates to:
  /// **'Sign In Again'**
  String get signInAgain;

  /// No description provided for @signIn.
  ///
  /// In en, this message translates to:
  /// **'Sign In'**
  String get signIn;

  /// No description provided for @sortedByPopular.
  ///
  /// In en, this message translates to:
  /// **'Sorted by Popular'**
  String get sortedByPopular;

  /// No description provided for @noNovelsMatch.
  ///
  /// In en, this message translates to:
  /// **'No Novels Match'**
  String get noNovelsMatch;

  /// No description provided for @resetFilters.
  ///
  /// In en, this message translates to:
  /// **'Reset Filters'**
  String get resetFilters;

  /// No description provided for @nothingHereYet.
  ///
  /// In en, this message translates to:
  /// **'Nothing Here Yet'**
  String get nothingHereYet;

  /// No description provided for @checkTheSpellingOrSearchAll.
  ///
  /// In en, this message translates to:
  /// **'Check the spelling, or search all your sources.'**
  String get checkTheSpellingOrSearchAll;

  /// No description provided for @searchAllSources.
  ///
  /// In en, this message translates to:
  /// **'Search All Sources'**
  String get searchAllSources;

  /// No description provided for @couldntLoadMore.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t load more.'**
  String get couldntLoadMore;

  /// No description provided for @closeSearch.
  ///
  /// In en, this message translates to:
  /// **'Close Search'**
  String get closeSearch;

  /// No description provided for @theSiteWantsToMakeSure.
  ///
  /// In en, this message translates to:
  /// **'The site wants to make sure you’re a person. Verify once, then come back.'**
  String get theSiteWantsToMakeSure;

  /// No description provided for @youreOffline.
  ///
  /// In en, this message translates to:
  /// **'You’re Offline'**
  String get youreOffline;

  /// No description provided for @theSiteMayBeDownYour.
  ///
  /// In en, this message translates to:
  /// **'The site may be down. Your library and downloads still work.'**
  String get theSiteMayBeDownYour;

  /// No description provided for @theSiteTookThisPageDown.
  ///
  /// In en, this message translates to:
  /// **'The site took this page down. Look for the novel on another source.'**
  String get theSiteTookThisPageDown;

  /// No description provided for @theSiteMayHaveChangedThe.
  ///
  /// In en, this message translates to:
  /// **'The site may have changed. The source may need an update.'**
  String get theSiteMayHaveChangedThe;

  /// No description provided for @verifyInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Verify in Browser'**
  String get verifyInBrowser;

  /// No description provided for @inLibrary.
  ///
  /// In en, this message translates to:
  /// **'In Library'**
  String get inLibrary;

  /// No description provided for @addToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Add to Library'**
  String get addToLibrary;

  /// No description provided for @addedToYourLibrary.
  ///
  /// In en, this message translates to:
  /// **'Added to your library'**
  String get addedToYourLibrary;

  /// No description provided for @removedFromYourLibrary.
  ///
  /// In en, this message translates to:
  /// **'Removed from your library'**
  String get removedFromYourLibrary;

  /// No description provided for @inYourLibrary.
  ///
  /// In en, this message translates to:
  /// **'In Your Library'**
  String get inYourLibrary;

  /// No description provided for @onlyTheNovelMoves.
  ///
  /// In en, this message translates to:
  /// **'Only the novel moves'**
  String get onlyTheNovelMoves;

  /// No description provided for @readFrom.
  ///
  /// In en, this message translates to:
  /// **'Read from'**
  String get readFrom;

  /// No description provided for @installAnotherSourceInBrowseExtensions.
  ///
  /// In en, this message translates to:
  /// **'Install another source in Browse › Extensions first.'**
  String get installAnotherSourceInBrowseExtensions;

  /// No description provided for @bestMatchFromAnySource.
  ///
  /// In en, this message translates to:
  /// **'Best match from any source'**
  String get bestMatchFromAnySource;

  /// No description provided for @recommendedChecksAllYourSources.
  ///
  /// In en, this message translates to:
  /// **'Recommended · checks all your sources'**
  String get recommendedChecksAllYourSources;

  /// No description provided for @options.
  ///
  /// In en, this message translates to:
  /// **'Options'**
  String get options;

  /// No description provided for @moveOptions.
  ///
  /// In en, this message translates to:
  /// **'Move Options'**
  String get moveOptions;

  /// No description provided for @findMatches.
  ///
  /// In en, this message translates to:
  /// **'Find Matches'**
  String get findMatches;

  /// No description provided for @nothingMovesUntilYouCheckThe.
  ///
  /// In en, this message translates to:
  /// **'Nothing moves until you check the matches.'**
  String get nothingMovesUntilYouCheckThe;

  /// No description provided for @findingMatches.
  ///
  /// In en, this message translates to:
  /// **'Finding Matches'**
  String get findingMatches;

  /// No description provided for @checking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get checking;

  /// No description provided for @waiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get waiting;

  /// No description provided for @notFound.
  ///
  /// In en, this message translates to:
  /// **'Not found'**
  String get notFound;

  /// No description provided for @youCanLeaveThisScreenWell.
  ///
  /// In en, this message translates to:
  /// **'You can leave this screen. We’ll finish in the background.'**
  String get youCanLeaveThisScreenWell;

  /// No description provided for @wontMove.
  ///
  /// In en, this message translates to:
  /// **'Won’t move'**
  String get wontMove;

  /// No description provided for @chooseAMatch.
  ///
  /// In en, this message translates to:
  /// **'Choose a Match'**
  String get chooseAMatch;

  /// No description provided for @foundOn.
  ///
  /// In en, this message translates to:
  /// **'Found on'**
  String get foundOn;

  /// No description provided for @notRight.
  ///
  /// In en, this message translates to:
  /// **'Not Right?'**
  String get notRight;

  /// No description provided for @searchManually.
  ///
  /// In en, this message translates to:
  /// **'Search Manually…'**
  String get searchManually;

  /// No description provided for @use.
  ///
  /// In en, this message translates to:
  /// **'Use'**
  String get use;

  /// No description provided for @reviewMatches.
  ///
  /// In en, this message translates to:
  /// **'Review Matches'**
  String get reviewMatches;

  /// No description provided for @tapANovelToPickAnother.
  ///
  /// In en, this message translates to:
  /// **'Tap a novel to pick another match, search, or skip it.'**
  String get tapANovelToPickAnother;

  /// No description provided for @choose.
  ///
  /// In en, this message translates to:
  /// **'Choose'**
  String get choose;

  /// No description provided for @noSourceHasThisYet.
  ///
  /// In en, this message translates to:
  /// **'No source has this yet'**
  String get noSourceHasThisYet;

  /// No description provided for @keepBothCopiesInstead.
  ///
  /// In en, this message translates to:
  /// **'Keep Both Copies Instead'**
  String get keepBothCopiesInstead;

  /// No description provided for @searchTheseSourcesInOrder.
  ///
  /// In en, this message translates to:
  /// **'Search These Sources, in Order'**
  String get searchTheseSourcesInOrder;

  /// No description provided for @dragToReorderBooktaleTriesThe.
  ///
  /// In en, this message translates to:
  /// **'Drag to reorder. Booktale tries the first source first. Tap one to stop searching it.'**
  String get dragToReorderBooktaleTriesThe;

  /// No description provided for @notSearched.
  ///
  /// In en, this message translates to:
  /// **'Not Searched'**
  String get notSearched;

  /// No description provided for @notSearchedTapToAdd.
  ///
  /// In en, this message translates to:
  /// **'Not searched · tap to add'**
  String get notSearchedTapToAdd;

  /// No description provided for @choosingAMatch.
  ///
  /// In en, this message translates to:
  /// **'Choosing a Match'**
  String get choosingAMatch;

  /// No description provided for @pickTheBestMatchForMe.
  ///
  /// In en, this message translates to:
  /// **'Pick the best match for me'**
  String get pickTheBestMatchForMe;

  /// No description provided for @takesTheSourceFurthestAheadIn.
  ///
  /// In en, this message translates to:
  /// **'Takes the source furthest ahead, in your order'**
  String get takesTheSourceFurthestAheadIn;

  /// No description provided for @letMeChooseEachOne.
  ///
  /// In en, this message translates to:
  /// **'Let me choose each one'**
  String get letMeChooseEachOne;

  /// No description provided for @showsEveryResultSoYouDecide.
  ///
  /// In en, this message translates to:
  /// **'Shows every result so you decide'**
  String get showsEveryResultSoYouDecide;

  /// No description provided for @bringAlong.
  ///
  /// In en, this message translates to:
  /// **'Bring Along'**
  String get bringAlong;

  /// No description provided for @readingProgress.
  ///
  /// In en, this message translates to:
  /// **'Reading Progress'**
  String get readingProgress;

  /// No description provided for @customCover.
  ///
  /// In en, this message translates to:
  /// **'Custom Cover'**
  String get customCover;

  /// No description provided for @afterMoving.
  ///
  /// In en, this message translates to:
  /// **'After Moving'**
  String get afterMoving;

  /// No description provided for @deleteOldDownloads.
  ///
  /// In en, this message translates to:
  /// **'Delete Old Downloads'**
  String get deleteOldDownloads;

  /// No description provided for @chaptersDownloadAgainWhenYouRead.
  ///
  /// In en, this message translates to:
  /// **'Chapters download again when you read'**
  String get chaptersDownloadAgainWhenYouRead;

  /// No description provided for @fineTuneSearch.
  ///
  /// In en, this message translates to:
  /// **'Fine-Tune Search'**
  String get fineTuneSearch;

  /// No description provided for @extraSearchWords.
  ///
  /// In en, this message translates to:
  /// **'Extra Search Words'**
  String get extraSearchWords;

  /// No description provided for @extraSearchWords2.
  ///
  /// In en, this message translates to:
  /// **'Extra Search Words'**
  String get extraSearchWords2;

  /// No description provided for @addedToEachTitleWhenSearching.
  ///
  /// In en, this message translates to:
  /// **'Added to each title when searching, e.g. the author’s name.'**
  String get addedToEachTitleWhenSearching;

  /// No description provided for @words.
  ///
  /// In en, this message translates to:
  /// **'Words'**
  String get words;

  /// No description provided for @optional.
  ///
  /// In en, this message translates to:
  /// **'Optional'**
  String get optional;

  /// No description provided for @onlyMatchesWithNewerChapters.
  ///
  /// In en, this message translates to:
  /// **'Only Matches with Newer Chapters'**
  String get onlyMatchesWithNewerChapters;

  /// No description provided for @hideNovelsWithNoMatch.
  ///
  /// In en, this message translates to:
  /// **'Hide Novels with No Match'**
  String get hideNovelsWithNoMatch;

  /// No description provided for @moveToNewSource2.
  ///
  /// In en, this message translates to:
  /// **'Move to New Source'**
  String get moveToNewSource2;

  /// No description provided for @pickTheMatchToReadFrom.
  ///
  /// In en, this message translates to:
  /// **'Pick the match to read from. Your place, notes and shelves move with you.'**
  String get pickTheMatchToReadFrom;

  /// No description provided for @current.
  ///
  /// In en, this message translates to:
  /// **'Current'**
  String get current;

  /// No description provided for @otherSources.
  ///
  /// In en, this message translates to:
  /// **'Other Sources'**
  String get otherSources;

  /// No description provided for @installAnotherSourceInBrowseExtensions2.
  ///
  /// In en, this message translates to:
  /// **'Install another source in Browse › Extensions to move this novel.'**
  String get installAnotherSourceInBrowseExtensions2;

  /// No description provided for @chaptersUnknown.
  ///
  /// In en, this message translates to:
  /// **'Chapters unknown'**
  String get chaptersUnknown;

  /// No description provided for @noMatchFound.
  ///
  /// In en, this message translates to:
  /// **'No match found'**
  String get noMatchFound;

  /// No description provided for @searching.
  ///
  /// In en, this message translates to:
  /// **'Searching…'**
  String get searching;

  /// No description provided for @searchWithADifferentTitle.
  ///
  /// In en, this message translates to:
  /// **'Search with a Different Title…'**
  String get searchWithADifferentTitle;

  /// No description provided for @searchManually2.
  ///
  /// In en, this message translates to:
  /// **'Search Manually'**
  String get searchManually2;

  /// No description provided for @alreadyInYourLibrary.
  ///
  /// In en, this message translates to:
  /// **'Already in Your Library'**
  String get alreadyInYourLibrary;

  /// No description provided for @openInLibrary.
  ///
  /// In en, this message translates to:
  /// **'Open in Library'**
  String get openInLibrary;

  /// No description provided for @addAnyway.
  ///
  /// In en, this message translates to:
  /// **'Add Anyway'**
  String get addAnyway;

  /// No description provided for @ratingsReviews.
  ///
  /// In en, this message translates to:
  /// **'Ratings & Reviews'**
  String get ratingsReviews;

  /// No description provided for @selectedChapters.
  ///
  /// In en, this message translates to:
  /// **'Selected chapters'**
  String get selectedChapters;

  /// No description provided for @chaptersIveDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Chapters I’ve downloaded'**
  String get chaptersIveDownloaded;

  /// No description provided for @everythingIveRead.
  ///
  /// In en, this message translates to:
  /// **'Everything I’ve read'**
  String get everythingIveRead;

  /// No description provided for @chooseChapters.
  ///
  /// In en, this message translates to:
  /// **'Choose chapters…'**
  String get chooseChapters;

  /// No description provided for @exportAsEpub.
  ///
  /// In en, this message translates to:
  /// **'Export as EPUB'**
  String get exportAsEpub;

  /// No description provided for @includeCover.
  ///
  /// In en, this message translates to:
  /// **'Include Cover'**
  String get includeCover;

  /// No description provided for @includeMyNotesAndHighlights.
  ///
  /// In en, this message translates to:
  /// **'Include My Notes & Highlights'**
  String get includeMyNotesAndHighlights;

  /// No description provided for @export.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get export;

  /// No description provided for @makesOneEpubFileYouCan.
  ///
  /// In en, this message translates to:
  /// **'Makes one .epub file you can open in any reader. Chapters not on your device are left out.'**
  String get makesOneEpubFileYouCan;

  /// No description provided for @leaveEmptyToShowNothing.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to show nothing.'**
  String get leaveEmptyToShowNothing;

  /// No description provided for @none.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get none;

  /// No description provided for @editNovel.
  ///
  /// In en, this message translates to:
  /// **'Edit Novel'**
  String get editNovel;

  /// No description provided for @cover.
  ///
  /// In en, this message translates to:
  /// **'Cover'**
  String get cover;

  /// No description provided for @chooseAPhoto.
  ///
  /// In en, this message translates to:
  /// **'Choose a Photo'**
  String get chooseAPhoto;

  /// No description provided for @useSourceCover.
  ///
  /// In en, this message translates to:
  /// **'Use Source Cover'**
  String get useSourceCover;

  /// No description provided for @details.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get details;

  /// No description provided for @author.
  ///
  /// In en, this message translates to:
  /// **'Author'**
  String get author;

  /// No description provided for @tags.
  ///
  /// In en, this message translates to:
  /// **'Tags'**
  String get tags;

  /// No description provided for @fromSource.
  ///
  /// In en, this message translates to:
  /// **'From source'**
  String get fromSource;

  /// No description provided for @changesOnlyShowInYourLibrary.
  ///
  /// In en, this message translates to:
  /// **'Changes only show in your library. Updates from the source never overwrite them.'**
  String get changesOnlyShowInYourLibrary;

  /// No description provided for @resetToSourceInfo.
  ///
  /// In en, this message translates to:
  /// **'Reset to Source Info'**
  String get resetToSourceInfo;

  /// No description provided for @resetToFileInfo.
  ///
  /// In en, this message translates to:
  /// **'Reset to File Info'**
  String get resetToFileInfo;

  /// No description provided for @editDetails.
  ///
  /// In en, this message translates to:
  /// **'Edit Details'**
  String get editDetails;

  /// No description provided for @localChangesNote.
  ///
  /// In en, this message translates to:
  /// **'Changes only show on this device.'**
  String get localChangesNote;

  /// No description provided for @couldntOpenDetails.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open this book\'s details.'**
  String get couldntOpenDetails;

  /// No description provided for @fetchMetadata.
  ///
  /// In en, this message translates to:
  /// **'Fetch Metadata'**
  String get fetchMetadata;

  /// No description provided for @novelSettings.
  ///
  /// In en, this message translates to:
  /// **'Novel Settings'**
  String get novelSettings;

  /// No description provided for @checkForNewChapters.
  ///
  /// In en, this message translates to:
  /// **'Check for New Chapters'**
  String get checkForNewChapters;

  /// No description provided for @notifyMe.
  ///
  /// In en, this message translates to:
  /// **'Notify Me'**
  String get notifyMe;

  /// No description provided for @downloadThemAutomatically.
  ///
  /// In en, this message translates to:
  /// **'Download Automatically'**
  String get downloadThemAutomatically;

  /// No description provided for @sameAsMyOtherNovels.
  ///
  /// In en, this message translates to:
  /// **'Same as my other novels'**
  String get sameAsMyOtherNovels;

  /// No description provided for @fontThemeAndSpacingFromSettings.
  ///
  /// In en, this message translates to:
  /// **'Font, theme and spacing from Settings'**
  String get fontThemeAndSpacingFromSettings;

  /// No description provided for @justForThisNovel.
  ///
  /// In en, this message translates to:
  /// **'Just for this novel'**
  String get justForThisNovel;

  /// No description provided for @changesInTheReaderStayWith.
  ///
  /// In en, this message translates to:
  /// **'Changes in the reader stay with this novel'**
  String get changesInTheReaderStayWith;

  /// No description provided for @chapterList.
  ///
  /// In en, this message translates to:
  /// **'Chapter List'**
  String get chapterList;

  /// No description provided for @showChapterTitles.
  ///
  /// In en, this message translates to:
  /// **'Show chapter titles'**
  String get showChapterTitles;

  /// No description provided for @showChapterNumbersOnly.
  ///
  /// In en, this message translates to:
  /// **'Show chapter numbers only'**
  String get showChapterNumbersOnly;

  /// No description provided for @useThisSortForAllNovels.
  ///
  /// In en, this message translates to:
  /// **'Use This Sort for All Novels'**
  String get useThisSortForAllNovels;

  /// No description provided for @newestFirst2.
  ///
  /// In en, this message translates to:
  /// **'Newest first'**
  String get newestFirst2;

  /// No description provided for @oldestFirst2.
  ///
  /// In en, this message translates to:
  /// **'Oldest first'**
  String get oldestFirst2;

  /// No description provided for @deleteDownloadedChapters.
  ///
  /// In en, this message translates to:
  /// **'Delete Downloaded Chapters'**
  String get deleteDownloadedChapters;

  /// No description provided for @linked.
  ///
  /// In en, this message translates to:
  /// **'Linked'**
  String get linked;

  /// No description provided for @source.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get source;

  /// No description provided for @resetToDefaults.
  ///
  /// In en, this message translates to:
  /// **'Reset to Defaults'**
  String get resetToDefaults;

  /// No description provided for @goToChapter.
  ///
  /// In en, this message translates to:
  /// **'Go to Chapter'**
  String get goToChapter;

  /// No description provided for @chapterName.
  ///
  /// In en, this message translates to:
  /// **'Chapter name'**
  String get chapterName;

  /// No description provided for @first1.
  ///
  /// In en, this message translates to:
  /// **'First · 1'**
  String get first1;

  /// No description provided for @showInList.
  ///
  /// In en, this message translates to:
  /// **'Show in List'**
  String get showInList;

  /// No description provided for @openChapter.
  ///
  /// In en, this message translates to:
  /// **'Open Chapter'**
  String get openChapter;

  /// No description provided for @noSourceReadsThisSiteYet.
  ///
  /// In en, this message translates to:
  /// **'No source reads this site yet'**
  String get noSourceReadsThisSiteYet;

  /// No description provided for @findACommunitySourceForIt.
  ///
  /// In en, this message translates to:
  /// **'Find a community source for it, or read it in your browser for now.'**
  String get findACommunitySourceForIt;

  /// No description provided for @findASource.
  ///
  /// In en, this message translates to:
  /// **'Find a Source'**
  String get findASource;

  /// No description provided for @signInOnceOnTheirPage.
  ///
  /// In en, this message translates to:
  /// **'Sign in once on their page to read them here.'**
  String get signInOnceOnTheirPage;

  /// No description provided for @youreOffline2.
  ///
  /// In en, this message translates to:
  /// **'You’re offline'**
  String get youreOffline2;

  /// No description provided for @seeAll.
  ///
  /// In en, this message translates to:
  /// **'See All'**
  String get seeAll;

  /// No description provided for @verify.
  ///
  /// In en, this message translates to:
  /// **'Verify'**
  String get verify;

  /// No description provided for @clear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clear;

  /// No description provided for @downloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading'**
  String get downloading;

  /// No description provided for @online.
  ///
  /// In en, this message translates to:
  /// **'Online'**
  String get online;

  /// No description provided for @onDevice.
  ///
  /// In en, this message translates to:
  /// **'On device'**
  String get onDevice;

  /// No description provided for @systemVoice.
  ///
  /// In en, this message translates to:
  /// **'System Voice'**
  String get systemVoice;

  /// No description provided for @played.
  ///
  /// In en, this message translates to:
  /// **'Played'**
  String get played;

  /// No description provided for @keepPlayingNextChapters.
  ///
  /// In en, this message translates to:
  /// **'Keep Playing Next Chapters'**
  String get keepPlayingNextChapters;

  /// No description provided for @stopsAtAMissingChapterOr.
  ///
  /// In en, this message translates to:
  /// **'Stops at a missing chapter or the end'**
  String get stopsAtAMissingChapterOr;

  /// No description provided for @chaptersDownloadAheadWhileYouListen.
  ///
  /// In en, this message translates to:
  /// **'Chapters download ahead while you listen.'**
  String get chaptersDownloadAheadWhileYouListen;

  /// No description provided for @readingSpeed.
  ///
  /// In en, this message translates to:
  /// **'Reading Speed'**
  String get readingSpeed;

  /// No description provided for @usesYourPhonesTextToSpeech.
  ///
  /// In en, this message translates to:
  /// **'Uses your device’s text-to-speech'**
  String get usesYourPhonesTextToSpeech;

  /// No description provided for @moreVoices.
  ///
  /// In en, this message translates to:
  /// **'More Voices…'**
  String get moreVoices;

  /// No description provided for @in1Hour.
  ///
  /// In en, this message translates to:
  /// **'In 1 Hour'**
  String get in1Hour;

  /// No description provided for @atEndOfChapter.
  ///
  /// In en, this message translates to:
  /// **'At End of Chapter'**
  String get atEndOfChapter;

  /// No description provided for @listening.
  ///
  /// In en, this message translates to:
  /// **'Listening'**
  String get listening;

  /// No description provided for @hideReadAlong.
  ///
  /// In en, this message translates to:
  /// **'Hide Read Along'**
  String get hideReadAlong;

  /// No description provided for @readAlong.
  ///
  /// In en, this message translates to:
  /// **'Read Along'**
  String get readAlong;

  /// No description provided for @back15Seconds.
  ///
  /// In en, this message translates to:
  /// **'Back 15 Seconds'**
  String get back15Seconds;

  /// No description provided for @forward15Seconds.
  ///
  /// In en, this message translates to:
  /// **'Forward 15 Seconds'**
  String get forward15Seconds;

  /// No description provided for @speed.
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get speed;

  /// No description provided for @endOfCh.
  ///
  /// In en, this message translates to:
  /// **'End of Ch.'**
  String get endOfCh;

  /// No description provided for @sleep.
  ///
  /// In en, this message translates to:
  /// **'Sleep'**
  String get sleep;

  /// No description provided for @continueInReader.
  ///
  /// In en, this message translates to:
  /// **'Continue in Reader'**
  String get continueInReader;

  /// No description provided for @stopsAtTheEndOfThis.
  ///
  /// In en, this message translates to:
  /// **'Stops at the end of this chapter'**
  String get stopsAtTheEndOfThis;

  /// No description provided for @readChapterTitles.
  ///
  /// In en, this message translates to:
  /// **'Read Chapter Titles'**
  String get readChapterTitles;

  /// No description provided for @voicesRunOnThisDeviceNothing.
  ///
  /// In en, this message translates to:
  /// **'Voices run on this device. Nothing you listen to is sent anywhere.'**
  String get voicesRunOnThisDeviceNothing;

  /// No description provided for @theChaptersDownloadAgainWhenYou.
  ///
  /// In en, this message translates to:
  /// **'The chapters download again when you read them online. Your place and notes stay.'**
  String get theChaptersDownloadAgainWhenYou;

  /// No description provided for @noDownloads.
  ///
  /// In en, this message translates to:
  /// **'No Downloads'**
  String get noDownloads;

  /// No description provided for @downloadChaptersFromANovelsPage.
  ///
  /// In en, this message translates to:
  /// **'Download chapters from a novel’s page to read them offline.'**
  String get downloadChaptersFromANovelsPage;

  /// No description provided for @resumeAll.
  ///
  /// In en, this message translates to:
  /// **'Resume All'**
  String get resumeAll;

  /// No description provided for @pauseAll.
  ///
  /// In en, this message translates to:
  /// **'Pause All'**
  String get pauseAll;

  /// No description provided for @onThisDevice.
  ///
  /// In en, this message translates to:
  /// **'On This Device'**
  String get onThisDevice;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @swipeAChapterToDeleteIt.
  ///
  /// In en, this message translates to:
  /// **'Swipe a chapter to delete it.'**
  String get swipeAChapterToDeleteIt;

  /// No description provided for @deleteAllDownloads.
  ///
  /// In en, this message translates to:
  /// **'Delete All Downloads'**
  String get deleteAllDownloads;

  /// No description provided for @deleteAllDownloads2.
  ///
  /// In en, this message translates to:
  /// **'Delete All Downloads?'**
  String get deleteAllDownloads2;

  /// No description provided for @on.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get on;

  /// No description provided for @allSources.
  ///
  /// In en, this message translates to:
  /// **'All Sources'**
  String get allSources;

  /// No description provided for @suggested.
  ///
  /// In en, this message translates to:
  /// **'Suggested'**
  String get suggested;

  /// No description provided for @fromSources.
  ///
  /// In en, this message translates to:
  /// **'From Sources'**
  String get fromSources;

  /// No description provided for @novelsAuthors.
  ///
  /// In en, this message translates to:
  /// **'Novels, authors'**
  String get novelsAuthors;

  /// No description provided for @incognitoIsOnSearchesWontBe.
  ///
  /// In en, this message translates to:
  /// **'Incognito is on. Searches won’t be saved.'**
  String get incognitoIsOnSearchesWontBe;

  /// No description provided for @yourTags.
  ///
  /// In en, this message translates to:
  /// **'Your Tags'**
  String get yourTags;

  /// No description provided for @searchesYourLibraryAndEveryInstalled.
  ///
  /// In en, this message translates to:
  /// **'Searches your library and every installed source.'**
  String get searchesYourLibraryAndEveryInstalled;

  /// No description provided for @showingResultsFromYourLibraryOnly.
  ///
  /// In en, this message translates to:
  /// **'Showing results from your library only.'**
  String get showingResultsFromYourLibraryOnly;

  /// No description provided for @noResults.
  ///
  /// In en, this message translates to:
  /// **'No Results'**
  String get noResults;

  /// No description provided for @siteCheckNeededToShowResults.
  ///
  /// In en, this message translates to:
  /// **'Site check needed to show results'**
  String get siteCheckNeededToShowResults;

  /// No description provided for @wordsReadThisSession.
  ///
  /// In en, this message translates to:
  /// **'Words read this session'**
  String get wordsReadThisSession;

  /// No description provided for @thisSession.
  ///
  /// In en, this message translates to:
  /// **'This Session'**
  String get thisSession;

  /// No description provided for @wordsRead.
  ///
  /// In en, this message translates to:
  /// **'words read'**
  String get wordsRead;

  /// No description provided for @readingTime.
  ///
  /// In en, this message translates to:
  /// **'Reading Time'**
  String get readingTime;

  /// No description provided for @wordsAMinute.
  ///
  /// In en, this message translates to:
  /// **'Words a Minute'**
  String get wordsAMinute;

  /// No description provided for @focus.
  ///
  /// In en, this message translates to:
  /// **'Focus'**
  String get focus;

  /// No description provided for @interrupted.
  ///
  /// In en, this message translates to:
  /// **'Interrupted'**
  String get interrupted;

  /// No description provided for @immersed.
  ///
  /// In en, this message translates to:
  /// **'Immersed'**
  String get immersed;

  /// No description provided for @noMetadataResults.
  ///
  /// In en, this message translates to:
  /// **'No matches. Try a shorter title.'**
  String get noMetadataResults;

  /// No description provided for @providerFailed.
  ///
  /// In en, this message translates to:
  /// **'{name} didn’t answer'**
  String providerFailed(String name);

  /// No description provided for @metadataUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t reach Open Library or Google Books. Check your connection.'**
  String get metadataUnreachable;

  /// No description provided for @applyMetadata.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get applyMetadata;

  /// No description provided for @currentValue.
  ///
  /// In en, this message translates to:
  /// **'Current: {value}'**
  String currentValue(String value);

  /// No description provided for @fromSourceName.
  ///
  /// In en, this message translates to:
  /// **'From {name}'**
  String fromSourceName(String name);

  /// No description provided for @tagCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 tag} other{{count} tags}}'**
  String tagCount(int count);

  /// No description provided for @tagsHint.
  ///
  /// In en, this message translates to:
  /// **'Separate tags with commas.'**
  String get tagsHint;

  /// No description provided for @cantBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Can’t be empty.'**
  String get cantBeEmpty;

  /// No description provided for @reset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get reset;

  /// No description provided for @resetFileTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset to file info?'**
  String get resetFileTitle;

  /// No description provided for @resetFileMessage.
  ///
  /// In en, this message translates to:
  /// **'Title, author, description, tags and cover go back to what the book file says.'**
  String get resetFileMessage;

  /// No description provided for @resetSourceTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset to source info?'**
  String get resetSourceTitle;

  /// No description provided for @resetSourceMessage.
  ///
  /// In en, this message translates to:
  /// **'Your title, author, description, tags and cover are replaced by the source’s.'**
  String get resetSourceMessage;

  /// No description provided for @couldntReset.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t reset this book.'**
  String get couldntReset;

  /// No description provided for @screenRotation.
  ///
  /// In en, this message translates to:
  /// **'Screen Rotation'**
  String get screenRotation;

  /// No description provided for @hideExtraTitlesCredits.
  ///
  /// In en, this message translates to:
  /// **'Hide Extra Titles & Credits'**
  String get hideExtraTitlesCredits;

  /// No description provided for @pitch.
  ///
  /// In en, this message translates to:
  /// **'Pitch'**
  String get pitch;

  /// No description provided for @refreshNovelDetails.
  ///
  /// In en, this message translates to:
  /// **'Refresh Novel Details'**
  String get refreshNovelDetails;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
