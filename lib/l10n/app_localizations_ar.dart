// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Arabic (`ar`).
class AppLocalizationsAr extends AppLocalizations {
  AppLocalizationsAr([String locale = 'ar']) : super(locale);

  @override
  String get sourceDetails => 'معلومات المحدث والكتاب';

  @override
  String get search => 'البحث';

  @override
  String get saveHadith => 'حفظ';

  @override
  String get savedHadith => 'محفوظ';

  @override
  String get removeFromSaved => 'إزالة من المحفوظات';

  @override
  String get favourites => 'المحفوظات';

  @override
  String get settings => 'الإعدادات';

  @override
  String get about => 'حول';

  @override
  String get readingSettings => 'نص الأحاديث والشرح';

  @override
  String get appearanceSettings => 'المظهر';

  @override
  String get generalSettings => 'عام';

  @override
  String get showSearchHistory => 'إظهار سجل البحث';

  @override
  String get privacySettings => 'الخصوصية والقياس الاختياري';

  @override
  String get theme => 'المظهر العام';

  @override
  String get fontFamily => 'نوع الخط';

  @override
  String get fontWeight => 'ثقل الخط';

  @override
  String get fontSize => 'حجم الخط';

  @override
  String get padding => 'الحشو';

  @override
  String resetSetting(String setting) {
    return 'استعادة القيمة الافتراضية لـ$setting';
  }

  @override
  String get systemTheme => 'إتباع النظام';

  @override
  String get lightTheme => 'الوضع النهاري';

  @override
  String get darkTheme => 'الوضع الليلي';

  @override
  String get normalWeight => 'عادي';

  @override
  String get boldWeight => 'عريض';

  @override
  String get close => 'إغلاق';

  @override
  String get copy => 'نسخ';

  @override
  String get retry => 'أعد المحاولة';

  @override
  String get tryAgain => 'حاول مرة أخرى';

  @override
  String get explanation => 'الشرح';

  @override
  String get similar => 'مشابهة';

  @override
  String get share => 'مشاركة';

  @override
  String get alternate => 'البديل الصحيح';

  @override
  String get similarHadiths => 'أحاديث مشابهة';

  @override
  String get noAlternate => 'لا يوجد بديل صحيح متاح';

  @override
  String get noSimilar => 'لا توجد أحاديث مشابهة';

  @override
  String get noSimilarForHadith => 'لا توجد أحاديث مشابهة لهذا الحديث';

  @override
  String get noExplanation => 'لا يوجد شرح لهذا الحديث';

  @override
  String get loadingExplanation => 'جارٍ البحث عن الشرح...';

  @override
  String get connectionError => 'خطأ بالإتصال بالإنترنت';

  @override
  String get timeout => 'نفذ الوقت';

  @override
  String get noResults => 'لا توجد نتائج';

  @override
  String get unexpectedError => 'خطأ غير متوقع';

  @override
  String get connectionHelp => 'تأكد من إتصالك بالإنترنت وأعد المحاولة';

  @override
  String get timeoutHelp => 'تأكد من إتصالك بإنترنت مستقر وأعد المحاولة';

  @override
  String get explanationTimeout => 'نفذ الوقت - تأكد من إتصالك بإنترنت مستقر';

  @override
  String get unexpectedHelp => 'حدث خطأ غير متوقع، حاول مرة أخرى';

  @override
  String get noResultsHelp => 'استخدم كلمات أو إعدادات أخرى';

  @override
  String get arabicOnlySearchNotice => 'يدعم البحث حاليًا اللغة العربية فقط.';

  @override
  String get serverUpdateRequired =>
      'يحتاج خادم البحث إلى تحديث لدعم استبعاد عوامل التصفية';

  @override
  String get serverUpdateHelp =>
      'حدّث الخادم أو اختر عددًا أقل من الخيارات للبحث';

  @override
  String get favouriteAddFailed => 'تعذّر حفظ الحديث';

  @override
  String get favouriteRemoveFailed => 'تعذّرت إزالة الحديث من المحفوظات';

  @override
  String get favouriteAdded => 'تم حفظ الحديث';

  @override
  String get favouriteRemoved => 'تمت إزالة الحديث من المحفوظات';

  @override
  String get undo => 'تراجع';

  @override
  String get restoreFailed => 'تعذر استعادة الحديث';

  @override
  String get emptyFavourites => 'لا توجد أحاديث محفوظة بعد';

  @override
  String get additionalInfo => 'معلومات إضافية';

  @override
  String get hideAdditionalInfo => 'إخفاء المعلومات الإضافية';

  @override
  String get noAdditionalInfo => 'لا تتوفر معلومات إضافية من المصدر';

  @override
  String get gradeExplanation => 'توضيح الحكم';

  @override
  String get takhrij => 'التخريج';

  @override
  String get categories => 'التصنيف الموضوعي';

  @override
  String get hadithSources => 'أصول الحديث';

  @override
  String get hadithChains => 'أصول الحديث وطرق إخراجه';

  @override
  String get author => 'المؤلف';

  @override
  String get reviewer => 'المراجع';

  @override
  String get publisher => 'دار النشر';

  @override
  String get edition => 'الطبعة';

  @override
  String get editionYear => 'سنة الطبعة';

  @override
  String get searchByName => 'ابحث بالاسم...';

  @override
  String get loadingOptions => 'جارٍ تحميل الخيارات...';

  @override
  String get noMatchingOptions => 'لا توجد خيارات مطابقة';

  @override
  String get emptySearch => 'لا يمكنك ترك خانة البحث فارغة';

  @override
  String get hideActiveFilters => 'إخفاء عوامل التصفية النشطة';

  @override
  String get showActiveFilters => 'إظهار عوامل التصفية النشطة';

  @override
  String get filters => 'التصفية';

  @override
  String get searchHint => 'تحقق من حديث...';

  @override
  String get searchAction => 'بحث';

  @override
  String get recentSearches => 'عمليات البحث الأخيرة';

  @override
  String get clearHistory => 'مسح';

  @override
  String get removeFromHistory => 'إزالة من السجل';

  @override
  String get clearSearch => 'مسح البحث';

  @override
  String get advancedSearch => 'البحث المتقدم';

  @override
  String get rememberFilters => 'تذكّر عوامل التصفية';

  @override
  String get rememberFiltersHelp => 'حفظها عند إعادة فتح التطبيق';

  @override
  String get specialistSearch => 'البحث للمتخصصين';

  @override
  String get enabled => 'مفعّل';

  @override
  String get disabled => 'غير مفعّل';

  @override
  String get searchMethod => 'طريقة البحث';

  @override
  String get searchRange => 'نطاق البحث';

  @override
  String get clearFilters => 'مسح';

  @override
  String get excludeWordsPlaceholder => 'مثال: السفر';

  @override
  String get excludeWordsHint => 'كلمات أو جملة تريد استبعادها';

  @override
  String get searchEmpty => 'ابحث عن حديث';

  @override
  String get anyWord => 'أي كلمة';

  @override
  String get allWords => 'جميع الكلمات';

  @override
  String get exactMatch => 'بحث مطابق';

  @override
  String get allHadiths => 'جميع الأحاديث';

  @override
  String get marfoo => 'الأحاديث المرفوعة';

  @override
  String get qudsi => 'الأحاديث القدسية';

  @override
  String get athar => 'آثار الصحابة';

  @override
  String get sharh => 'شروح الأحاديث';

  @override
  String get grade => 'درجة الحديث';

  @override
  String get scholar => 'المحدث';

  @override
  String get book => 'الكتاب';

  @override
  String get narrator => 'الراوي';

  @override
  String get allGrades => 'جميع الدرجات';

  @override
  String get sahih => 'أحاديث صحيحة';

  @override
  String get sahihChains => 'أحاديث أسانيدها صحيحة';

  @override
  String get weak => 'أحاديث ضعيفة';

  @override
  String get weakChains => 'أحاديث أسانيدها ضعيفة';

  @override
  String get allScholars => 'جميع المحدثين';

  @override
  String get allBooks => 'جميع الكتب';

  @override
  String get allNarrators => 'جميع الرواة';

  @override
  String get specialists => 'للمتخصصين';

  @override
  String get consentTitle => 'الموافقة على مشاركة البيانات';

  @override
  String get consentDescription =>
      'المشاركة اختيارية. أزل علامة أي خيار لا ترغب في تفعيله.';

  @override
  String get analyticsConsent => 'أوافق على مشاركة إحصاءات الاستخدام.';

  @override
  String get diagnosticsConsent => 'أوافق على مشاركة تقارير الأعطال.';

  @override
  String get continueAction => 'متابعة';

  @override
  String get unsavedChangesTitle => 'تغييرات غير محفوظة';

  @override
  String get unsavedChangesMessage => 'هل تريد حفظ تغييراتك قبل المغادرة؟';

  @override
  String get cancel => 'إلغاء';

  @override
  String get discardChanges => 'المغادرة دون حفظ';

  @override
  String get save => 'حفظ';

  @override
  String get privacyPolicy => 'سياسة الخصوصية';

  @override
  String get privacyOpenFailed => 'تعذر فتح سياسة الخصوصية.';

  @override
  String get consentSaveFailed =>
      'تعذر حفظ الاختيار أو تشغيل الخدمة. حاول مرة أخرى.';

  @override
  String get diagnosticsFailed => 'تعذر تشغيل تقارير الأعطال حالياً.';

  @override
  String get analyticsFailed => 'تعذر تشغيل إحصاءات الاستخدام حالياً.';

  @override
  String get updateCheckFailed =>
      'تعذر التحقق من التحديثات. حاول مرة أخرى لاحقاً.';

  @override
  String get upToDate => 'أنت تستخدم أحدث إصدار متاح.';

  @override
  String get updateAvailable => 'تحديث جديد متاح';

  @override
  String get later => 'لاحقاً';

  @override
  String get updateNow => 'تحديث الآن';

  @override
  String get updateOpenFailed => 'تعذر فتح صفحة التحديث. حاول مرة أخرى لاحقاً.';

  @override
  String get checkingUpdates => 'جارٍ التحقق…';

  @override
  String get checkUpdates => 'التحقق من التحديثات';

  @override
  String get aboutDescription =>
      'Hadith Searcher تطبيق مجاني ومفتوح المصدر للبحث في الأحاديث النبوية والاطّلاع على شروحها ومصادرها وأحكام المحدثين عليها. يجمع معلومات الحديث في مكان واحد لتيسير قراءته ودراسته.';

  @override
  String get sourceCredit => 'مصدر الأحاديث والمعلومات هو موقع ';

  @override
  String get usingApi => ' عبر ';

  @override
  String get code => 'الكود';

  @override
  String get support => 'دعم';

  @override
  String get update => 'تحديث';

  @override
  String get contactDeveloper => 'تواصل مع المطور';

  @override
  String get website => 'الموقع';

  @override
  String get email => 'البريد';

  @override
  String get licenses => 'تراخيص المكتبات والخطوط';

  @override
  String get language => 'اللغة / Language';

  @override
  String get welcomeTitle => 'مرحباً بك في Hadith Searcher';

  @override
  String get welcomeDescription => 'اختر اللغة والمظهر، وغيّرهما متى شئت.';

  @override
  String get apiLanguageNotice =>
      'تبقى الأحاديث ومحتويات المصدر باللغة العربية.';

  @override
  String get preferencesSaveFailed => 'تعذر حفظ الإعدادات. حاول مرة أخرى.';

  @override
  String get backToTop => 'العودة إلى الأعلى';

  @override
  String selectedCount(int count) {
    return 'المحدد: $count';
  }

  @override
  String infoAbout(String name) {
    return 'معلومات عن $name';
  }

  @override
  String optionsLoadFailed(String error) {
    return 'تعذر تحميل جميع الخيارات. $error';
  }

  @override
  String infoLoadFailed(String error) {
    return 'تعذر تحميل المعلومات. $error';
  }

  @override
  String additionalInfoLoadFailed(String error) {
    return 'تعذر تحميل المعلومات الإضافية. $error';
  }

  @override
  String allExcept(String names) {
    return 'الجميع باستثناء $names';
  }

  @override
  String excludedWords(String words) {
    return 'استبعاد: $words';
  }

  @override
  String sourceLabel(String source) {
    return 'المصدر: $source';
  }

  @override
  String chainLabel(String chain) {
    return 'الإسناد: $chain';
  }

  @override
  String textLabel(String text) {
    return 'المتن: $text';
  }

  @override
  String narratorLabel(String name) {
    return 'الراوي: $name';
  }

  @override
  String pageLabel(String number) {
    return 'الصفحة أو الرقم: $number';
  }

  @override
  String gradeLabel(String grade) {
    return 'خلاصة حكم المحدث: $grade';
  }

  @override
  String scholarGradeLabel(String scholar, String grade) {
    return 'حكم $scholar: $grade';
  }

  @override
  String get arabicLanguage => 'العربية';

  @override
  String get englishLanguage => 'English';

  @override
  String get colorScheme => 'لوحة الألوان';

  @override
  String get classicColorScheme => 'كلاسيكي';

  @override
  String get sepiaColorScheme => 'بني دافئ';

  @override
  String get slateColorScheme => 'أزرق رمادي';

  @override
  String get forestColorScheme => 'أخضر هادئ';

  @override
  String get highContrastColorScheme => 'تباين عالٍ';

  @override
  String get lavenderColorScheme => 'لافندر';

  @override
  String get roseColorScheme => 'وردي';

  @override
  String get oceanColorScheme => 'أزرق مخضر';

  @override
  String get amberColorScheme => 'كهرماني';

  @override
  String get graphiteColorScheme => 'رمادي محايد';

  @override
  String updateFrom(String source) {
    return 'التحديث من $source';
  }

  @override
  String get automaticUpdateChecks => 'التحقق التلقائي من التحديثات';

  @override
  String get notifications => 'الإشعارات';

  @override
  String get notificationHistory => 'سجل الإشعارات';

  @override
  String get notificationsSetupTitle => 'الإشعارات';

  @override
  String get notificationsSetupDescription =>
      'استقبل أحاديث وتحديثات التطبيق والتنبيهات. يمكنك تغيير هذا في أي وقت من الإعدادات.';

  @override
  String get notificationsPermissionDenied =>
      'الإشعارات متوقفة في إعدادات النظام.';

  @override
  String get openSettings => 'فتح الإعدادات';

  @override
  String get searchHadith => 'البحث عن الحديث';

  @override
  String get openLink => 'فتح الرابط';

  @override
  String get linkOpenFailed => 'تعذر فتح الرابط.';

  @override
  String get emptyNotificationHistory => 'لا توجد إشعارات بعد';

  @override
  String get notificationHistoryLoadFailed =>
      'تعذر تحميل الإشعارات. اسحب للأسفل للمحاولة مرة أخرى.';

  @override
  String get today => 'اليوم';

  @override
  String get yesterday => 'أمس';

  @override
  String get exportData => 'تصدير البيانات';

  @override
  String get importData => 'استيراد البيانات';

  @override
  String get exportAction => 'تصدير';

  @override
  String get importAction => 'استيراد';

  @override
  String get allData => 'الكل';

  @override
  String get savedHadiths => 'الأحاديث المحفوظة';

  @override
  String get savedFilters => 'عوامل التصفية المحفوظة';

  @override
  String get searchHistory => 'سجل البحث';

  @override
  String get dataExported => 'تم تصدير البيانات.';

  @override
  String get dataExportFailed => 'تعذر تصدير البيانات. حاول مرة أخرى.';

  @override
  String get dataImported => 'تم استيراد البيانات.';

  @override
  String get dataImportFailed => 'تعذر استيراد البيانات. حاول مرة أخرى.';

  @override
  String get invalidBackupFile => 'هذا الملف ليس نسخة احتياطية صالحة.';
}
