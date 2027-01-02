import '../account_collection.dart';
import 'douyin_models.dart';
import 'douyin_parser.dart';

class DouyinFavoriteStore extends AccountCollection<DouyinFavoriteItem> {
  DouyinFavoriteStore()
    : super('douyinFavorites.v1', DouyinFavoriteItem.fromJson);
  static final instance = DouyinFavoriteStore();
  String? _id(String value) {
    try {
      final parsed = parseDouyinInput(value);
      return parsed.awemeId;
    } catch (_) {
      return null;
    }
  }

  bool isFavorite(String value) => contains(_id(value) ?? '');
  Future<bool> remove(String value) =>
      change((items) => items.remove(_id(value)) != null);
}
