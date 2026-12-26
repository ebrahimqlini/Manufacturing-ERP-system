import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Picks product photos from the camera or gallery and stores them inside the
/// app documents folder.
///
/// The database only keeps the stored path, so photos stay available while the
/// app data is intact and customer screens never depend on a temporary cache
/// file that Android may clear.
class ProductImageService {
  ProductImageService({ImagePicker? picker})
    : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  /// Opens the camera or gallery. Returns null when the user cancels.
  Future<File?> pick(ImageSource source) async {
    final picked = await _picker.pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
    );
    if (picked == null) return null;
    return File(picked.path);
  }

  /// Copies the picked photo into permanent app storage and returns its path.
  Future<String> persist(File source) async {
    final directory = await _imagesDirectory();
    final target = File(
      '${directory.path}${Platform.pathSeparator}'
      '${DateTime.now().toUtc().microsecondsSinceEpoch}${_extension(source.path)}',
    );
    await source.copy(target.path);
    return target.path;
  }

  /// Removes a previously stored photo. Missing files are ignored.
  Future<void> delete(String? path) async {
    if (path == null || path.trim().isEmpty) return;
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  /// Returns the stored photo when it still exists on disk.
  ///
  /// Screens use this instead of `FileImage` directly so a deleted or restored
  /// file gracefully falls back to the placeholder icon.
  static File? existingFile(String? path) {
    if (path == null || path.trim().isEmpty) return null;
    final file = File(path);
    return file.existsSync() ? file : null;
  }

  Future<Directory> _imagesDirectory() async {
    final root = await getApplicationDocumentsDirectory();
    final directory = Directory(
      '${root.path}${Platform.pathSeparator}product_images',
    );
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  static String _extension(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0) return '.jpg';
    final extension = path.substring(dot).toLowerCase();
    return const {'.jpg', '.jpeg', '.png', '.webp', '.heic'}.contains(extension)
        ? extension
        : '.jpg';
  }
}
