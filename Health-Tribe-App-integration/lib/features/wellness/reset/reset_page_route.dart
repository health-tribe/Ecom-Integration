import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

Route<T> buildResetSlideRoute<T>(Widget page) {
  return CupertinoPageRoute<T>(builder: (context) => page);
}
