class MovieStreamMetadata {
  int? movieId;
  String? movieName;
  int? releaseYear;
  String? posterPath;
  String? backdropPath;
  int? elapsed;
  bool? isAdult;
  String? releaseDate;
  /// TMDB runtime in minutes, when the caller has it. Travancore
  /// (YouTube) matches a candidate's duration against it; null means
  /// the provider falls back to its strict mode. Not every
  /// construction site has a runtime (recommendations and offline
  /// downloads do not), so this stays optional.
  int? runtime;
  String? originalLanguage;
  List<String> genres;
  List<String> languages;
  List<String> countries;
  List<MovieRecommendation>? recommendations; // Top 10 recommended movies
  Function(int movieId)? onMovieChange; // Callback to load new movie

  int? get effectiveReleaseYear {
    if (releaseYear != null && releaseYear! > 0) return releaseYear;
    final raw = releaseDate?.trim() ?? '';
    if (raw.isEmpty) return null;
    final y = int.tryParse(raw.split('-').first);
    return (y != null && y > 0) ? y : null;
  }

  MovieStreamMetadata({
    required this.backdropPath,
    required this.elapsed,
    required this.movieId,
    required this.movieName,
    required this.posterPath,
    required this.releaseYear,
    required this.isAdult,
    required this.releaseDate,
    this.runtime,
    this.originalLanguage,
    this.genres = const <String>[],
    this.languages = const <String>[],
    this.countries = const <String>[],
    this.recommendations,
    this.onMovieChange,
  });
}

// Metadata for recommended movies
class MovieRecommendation {
  final int movieId;
  final String title;
  final String? posterPath;
  final String? backdropPath;
  final String? overview;
  final num? voteAverage;
  final String? releaseDate;
  final String? originalLanguage;
  final List<int> genreIds;
  final bool castMatch;

  MovieRecommendation({
    required this.movieId,
    required this.title,
    this.posterPath,
    this.backdropPath,
    this.overview,
    this.voteAverage,
    this.releaseDate,
    this.originalLanguage,
    this.genreIds = const <int>[],
    this.castMatch = false,
  });

  factory MovieRecommendation.fromMovie(
    dynamic movie, {
    bool castMatch = false,
  }) {
    final rawGenres = movie.genreIds;
    final genres = rawGenres is List<int>
        ? List<int>.unmodifiable(rawGenres)
        : const <int>[];
    return MovieRecommendation(
      movieId: movie.id ?? 0,
      title: movie.title ?? 'Unknown Title',
      posterPath: movie.posterPath,
      backdropPath: movie.backdropPath,
      overview: movie.overview,
      voteAverage: movie.voteAverage,
      releaseDate: movie.releaseDate,
      originalLanguage: movie.originalLanguage,
      genreIds: genres,
      castMatch: castMatch,
    );
  }
}
