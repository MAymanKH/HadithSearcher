import 'hadith_citation.dart';
import 'hadith_details.dart';

/// Represents a Hadith with all its metadata from the API.
class Hadith {
  final String id;
  final String text;
  final String rawi;
  final String mohdith;
  final String book;
  final String numberOrPage;
  final String grade;
  final String explainGrade;
  final String takhrij;
  final String? bookId;
  final String? mohdithId;
  final List<HadithCategory> categories;
  final bool hasUsulHadith;
  final bool hasSharhMetadata;
  final String? sharhId;
  final String? explanation;
  final bool hasSimilarHadith;
  final bool hasAlternateHadithSahih;

  const Hadith({
    required this.id,
    required this.text,
    required this.rawi,
    required this.mohdith,
    required this.book,
    required this.numberOrPage,
    required this.grade,
    this.explainGrade = '',
    this.takhrij = '',
    this.bookId,
    this.mohdithId,
    this.categories = const [],
    this.hasUsulHadith = false,
    this.hasSharhMetadata = false,
    this.sharhId,
    this.explanation,
    this.hasSimilarHadith = false,
    this.hasAlternateHadithSahih = false,
  });

  /// Creates a Hadith from API JSON response.
  factory Hadith.fromJson(Map<String, dynamic> json) {
    final rawSharh = json['sharhMetadata'];
    final sharh = rawSharh is Map<String, dynamic> ? rawSharh : null;
    final sharhId = sharh?['id']?.toString();
    final rawExplanation = sharh?['sharh'];
    final explanation = rawExplanation is String ? rawExplanation : null;
    final rawCategories = json['categories'];
    return Hadith(
      id: json['hadithId']?.toString() ?? '',
      text: _stringField(json['hadith']),
      rawi: _stringField(json['rawi']),
      mohdith: _stringField(json['mohdith']),
      book: _stringField(json['book']),
      numberOrPage: _stringField(json['numberOrPage']),
      grade: _stringField(json['grade']),
      explainGrade: _stringField(json['explainGrade']),
      takhrij: _stringField(json['takhrij']),
      bookId: json['bookId']?.toString(),
      mohdithId: json['mohdithId']?.toString(),
      categories: rawCategories is List
          ? rawCategories
                .whereType<Map<String, dynamic>>()
                .map(HadithCategory.fromJson)
                .where((category) => category.name.trim().isNotEmpty)
                .toList()
          : const [],
      hasUsulHadith: json['hasUsulHadith'] == true,
      hasSharhMetadata: json['hasSharhMetadata'] == true,
      sharhId: sharhId == null || sharhId.isEmpty || sharhId == '0'
          ? null
          : sharhId,
      explanation: explanation?.trim().isNotEmpty == true ? explanation : null,
      hasSimilarHadith: json['hasSimilarHadith'] == true,
      hasAlternateHadithSahih: json['hasAlternateHadithSahih'] == true,
    );
  }

  static String _stringField(Object? value) =>
      value is String ? value : (value?.toString() ?? '');

  Map<String, dynamic> toJson() => {
    'hadithId': id,
    'hadith': text,
    'rawi': rawi,
    'mohdith': mohdith,
    'book': book,
    'numberOrPage': numberOrPage,
    'grade': grade,
    'explainGrade': explainGrade,
    'takhrij': takhrij,
    'bookId': bookId,
    'mohdithId': mohdithId,
    'categories': [
      for (final category in categories)
        {'id': category.id, 'name': category.name},
    ],
    'hasUsulHadith': hasUsulHadith,
    'hasSharhMetadata': hasSharhMetadata,
    'sharhMetadata': {
      'id': sharhId,
      'isContainSharh': explanation != null,
      if (explanation != null) 'sharh': explanation,
    },
    'hasSimilarHadith': hasSimilarHadith,
    'hasAlternateHadithSahih': hasAlternateHadithSahih,
  };

  bool get hasExplanation =>
      hasSharhMetadata ||
      (sharhId != null && sharhId!.isNotEmpty && sharhId != '0') ||
      explanation?.trim().isNotEmpty == true;

  /// Creates a Hadith from local database row.
  factory Hadith.fromDatabase(Map<String, dynamic> row) {
    final citation = HadithCitation.tryParse(row['hadithinfo'] ?? '');
    return Hadith(
      id: row['hadithid'] ?? '',
      text: row['hadithtext'] ?? '',
      rawi: citation?.rawi ?? '',
      mohdith: citation?.mohdith ?? '',
      book: citation?.book ?? '',
      numberOrPage: citation?.numberOrPage ?? '',
      grade: citation?.grade ?? '',
      hasSharhMetadata: false,
      sharhId: null,
    );
  }

  /// Converts to map for database insertion.
  Map<String, dynamic> toDatabase() {
    return {'hadithid': id, 'hadithtext': text, 'hadithinfo': formattedInfo};
  }

  HadithCitation get citation => HadithCitation(
    rawi: rawi,
    mohdith: mohdith,
    book: book,
    numberOrPage: numberOrPage,
    grade: grade,
  );

  /// Formatted hadith info string for display.
  String get formattedInfo => citation.formattedInfo;

  /// Full text for sharing.
  String get shareText => '$text\n\n${citation.combinedInfo}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Hadith && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
