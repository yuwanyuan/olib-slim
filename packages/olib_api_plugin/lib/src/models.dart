/// Data models exposed by the Olib API plugin.
///
/// Field names and nullability mirror the usage in the app code:
/// - [Book.id] / [Book.title] / [User.id] / [User.name] / [User.email] are
///   non-null; every other field is optional.
/// - [ApiResponse.meta] backs pagination (`meta['total_pages']`).

/// A book as returned by the Z-Library API.
class Book {
  final int id;
  final String title;
  final String? author;
  final String? cover;
  final String? extension;
  final String? hash;
  final int? year;
  final String? interestScore;
  final String? filesizeString;
  final String? description;
  final String? publisher;
  final int? pages;
  final String? language;
  final String? series;
  final String? readOnlineUrl;

  const Book({
    required this.id,
    required this.title,
    this.author,
    this.cover,
    this.extension,
    this.hash,
    this.year,
    this.interestScore,
    this.filesizeString,
    this.description,
    this.publisher,
    this.pages,
    this.language,
    this.series,
    this.readOnlineUrl,
  });
}

/// A signed-in user profile.
class User {
  final String id;
  final String name;
  final String email;
  final String remixUserkey;
  final int downloadsLeft;

  const User({
    required this.id,
    required this.name,
    required this.email,
    this.remixUserkey = '',
    this.downloadsLeft = 0,
  });
}

/// Envelope for every API call.
class ApiResponse<T> {
  final bool success;
  final T? data;
  final String? error;
  final Map<String, dynamic>? meta;
  final String? message;

  const ApiResponse({
    required this.success,
    this.data,
    this.error,
    this.meta,
    this.message,
  });
}
