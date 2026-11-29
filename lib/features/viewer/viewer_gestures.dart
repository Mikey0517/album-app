import 'package:flutter/material.dart';

/// 下滑关闭图片：用 Listener 直接看原始指针事件，不参与手势竞技场。
///
/// 之前用的是 onVerticalDragUpdate，它和 InteractiveViewer 的缩放识别器抢手势，
/// 双指缩放时经常被纵向拖动先抢走，导致「放大很难触发」。
class ViewerDismissGesture extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final ValueChanged<double> onDragUpdate;
  final ValueChanged<double> onDragEnd;
  final VoidCallback? onCancel;

  const ViewerDismissGesture({
    super.key,
    required this.child,
    required this.enabled,
    required this.onDragUpdate,
    required this.onDragEnd,
    this.onCancel,
  });

  @override
  State<ViewerDismissGesture> createState() => _ViewerDismissGestureState();
}

class _ViewerDismissGestureState extends State<ViewerDismissGesture> {
  int? _pointer;
  bool _multi = false;
  double _moved = 0;

  /// 手势累计位移：用来判断这次到底是横向还是纵向。
  Offset _total = Offset.zero;

  /// 0 = 还没定方向；1 = 下拉关闭；-1 = 横向滑动（交还给翻页，不关闭）。
  int _axis = 0;

  /// 方向判定前允许的抖动。
  static const double _slop = 10;

  /// 纵向要明显大于横向才算下拉（1.15 倍），避免斜着滑就退出。
  static const double _axisBias = 1.15;

  void _reset() {
    _pointer = null;
    _multi = false;
    _moved = 0;
    _total = Offset.zero;
    _axis = 0;
  }

  @override
  void didUpdateWidget(covariant ViewerDismissGesture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _pointer != null) {
      // 放大后关闭手势失效，清掉当前跟踪的指针，避免下次误判成多指。
      _reset();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (_pointer == null) {
          _pointer = event.pointer;
          _moved = 0;
          _multi = false;
          _total = Offset.zero;
          _axis = 0;
        } else if (!_multi) {
          // 第二根手指落下：用户是想缩放，不是下滑关闭。
          _multi = true;
          _axis = -1;
          widget.onCancel?.call();
        }
      },
      onPointerMove: (event) {
        if (_multi || event.pointer != _pointer) return;
        _total += event.delta;
        if (_axis == 0) {
          if (_total.dx.abs() + _total.dy.abs() < _slop) return;
          // 明显横向：这次手势归翻页，不进入关闭；明显纵向才进入关闭。
          _axis = _total.dy.abs() >= _total.dx.abs() * _axisBias ? 1 : -1;
          if (_axis == -1) widget.onCancel?.call();
        }
        if (_axis != 1) return;
        if (event.delta.dy <= 0) return;
        _moved += event.delta.dy;
        widget.onDragUpdate(event.delta.dy);
      },
      onPointerUp: (event) {
        if (event.pointer != _pointer) return;
        final dismissed = _axis == 1 && _moved > 0;
        _reset();
        if (dismissed) {
          widget.onDragEnd(0);
        } else {
          // 横向滑动 / 点了没动：把可能已经积累的偏移复位。
          widget.onCancel?.call();
        }
      },
      onPointerCancel: (event) {
        if (event.pointer != _pointer) return;
        _reset();
        widget.onCancel?.call();
      },
      child: widget.child,
    );
  }
}
