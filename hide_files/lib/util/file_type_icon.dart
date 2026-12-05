import 'package:flutter/material.dart';

import '../domain/names.dart';

IconData fileTypeIcon(String name) {
  final ext = extensionOf(name);
  return switch (ext) {
    '.jpg' ||
    '.jpeg' ||
    '.png' ||
    '.gif' ||
    '.bmp' ||
    '.webp' ||
    '.svg' ||
    '.ico' ||
    '.heic' ||
    '.tiff' => Icons.image_outlined,
    '.mp4' ||
    '.mkv' ||
    '.mov' ||
    '.avi' ||
    '.wmv' ||
    '.webm' ||
    '.flv' ||
    '.m4v' => Icons.movie_outlined,
    '.mp3' ||
    '.wav' ||
    '.flac' ||
    '.aac' ||
    '.ogg' ||
    '.m4a' ||
    '.wma' => Icons.audiotrack_outlined,
    '.pdf' => Icons.picture_as_pdf_outlined,
    '.doc' || '.docx' || '.rtf' || '.odt' => Icons.description_outlined,
    '.xls' || '.xlsx' || '.csv' || '.ods' => Icons.table_chart_outlined,
    '.ppt' || '.pptx' || '.odp' => Icons.slideshow_outlined,
    '.txt' || '.md' || '.log' || '.ini' || '.cfg' => Icons.article_outlined,
    '.zip' ||
    '.rar' ||
    '.7z' ||
    '.tar' ||
    '.gz' ||
    '.bz2' ||
    '.xz' => Icons.folder_zip_outlined,
    '.exe' ||
    '.msi' ||
    '.bat' ||
    '.cmd' ||
    '.ps1' ||
    '.dll' => Icons.terminal_outlined,
    '.json' ||
    '.xml' ||
    '.yaml' ||
    '.yml' ||
    '.toml' ||
    '.html' ||
    '.css' ||
    '.js' ||
    '.ts' ||
    '.dart' ||
    '.py' ||
    '.java' ||
    '.c' ||
    '.cpp' ||
    '.h' ||
    '.cs' ||
    '.go' ||
    '.rs' ||
    '.sql' ||
    '.sh' => Icons.code_outlined,
    '.ttf' || '.otf' || '.woff' || '.woff2' => Icons.font_download_outlined,
    _ => Icons.insert_drive_file_outlined,
  };
}

/// Accent color for a file type, or null to use the default icon color.
Color? fileTypeColor(BuildContext context, String name) {
  final colorScheme = Theme.of(context).colorScheme;
  return switch (extensionOf(name)) {
    '.pdf' => colorScheme.error,
    '.jpg' ||
    '.jpeg' ||
    '.png' ||
    '.gif' ||
    '.bmp' ||
    '.webp' ||
    '.heic' => colorScheme.tertiary,
    '.mp4' || '.mkv' || '.mov' || '.avi' || '.webm' => colorScheme.tertiary,
    '.mp3' || '.wav' || '.flac' || '.m4a' => colorScheme.secondary,
    '.zip' || '.rar' || '.7z' => colorScheme.secondary,
    _ => null,
  };
}
