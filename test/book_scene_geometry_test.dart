import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/render/book_scene_geometry.dart';

void main() {
  test('封壳绕书脊转动且保持尺寸', () {
    const book = BookSceneGeometry();
    final hinge = book.coverPoint(0, .5, 0);
    final openHinge = book.coverPoint(0, .5, math.pi);
    expect(openHinge.x, closeTo(hinge.x, 1e-9));
    expect(openHinge.z, closeTo(hinge.z, 1e-9));
    final edge = book.coverPoint(1, .5, math.pi / 2);
    expect(edge.x, closeTo(hinge.x, 1e-9));
    expect(edge.z, lessThan(hinge.z));
    expect(book.coverPoint(1, 1, 0).y - book.coverPoint(1, 0, 0).y, 1);
  });

  test('相机投影保留中心并体现近大远小', () {
    final camera = BookCamera(center: const Offset(100, 100), scale: 100);
    expect(camera.project(const BookPoint(0, 0, 0)), const Offset(100, 100));
    final near = camera.project(const BookPoint(1, 0, -1));
    final far = camera.project(const BookPoint(1, 0, 1));
    expect(near.dx, greaterThan(far.dx));
  });
}
