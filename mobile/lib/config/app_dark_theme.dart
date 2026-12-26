import 'package:flutter/material.dart';

import 'design_tokens.dart';

/// Dark counterpart of the 2027 design foundation.
ThemeData darkTheme(String localeCode) => AppDesignSystem.theme(
      Brightness.dark,
      fontFamily: localeCode == 'ar' ? 'Cairo' : 'Roboto',
    );
