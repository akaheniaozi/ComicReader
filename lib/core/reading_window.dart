class ReadingWindow {
  int page = 0;
  int direction = 1;
  int generation = 0;
  void move(int target) {
    if (target != page) direction = target > page ? 1 : -1;
    page = target;
    generation++;
  }

  int rank(int index) {
    final delta = (index - page) * direction;
    return delta < 0 ? 2 - delta : delta;
  }

  static int depth(int selected, {bool metered = false, bool slow = false}) =>
      selected.clamp(
        0,
        slow
            ? 3
            : metered
            ? 4
            : 12,
      );
  static int behind(int depth) => switch (depth) {
    0 => 0,
    <= 3 => 1,
    4 => 2,
    <= 8 => 3,
    _ => 4,
  };

  bool contains(int i, int depth) {
    final delta = (i - page) * direction;
    return depth > 0 && delta >= -behind(depth) && delta <= depth;
  }

  Iterable<int> ahead(int count, {required int depth}) =>
      targets(page, direction, count, depth: depth);

  // Give the first two forward pages priority, then weave in nearby back pages.
  static Iterable<int> targets(
    int page,
    int direction,
    int count, {
    required int depth,
    bool Function(int)? occupied,
  }) sync* {
    bool wanted(int i) => i >= 0 && i < count && !(occupied?.call(i) ?? false);
    final back = behind(depth);
    for (var step = 1; step <= depth; step++) {
      final forward = page + direction * step;
      if (wanted(forward)) yield forward;
      if (step > 1 && step <= back + 1) {
        final previous = page - direction * (step - 1);
        if (wanted(previous)) yield previous;
      }
    }
  }
}
