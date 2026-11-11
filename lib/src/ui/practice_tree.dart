import 'package:flutter/material.dart';
import 'package:flutter_fancy_tree_view2/flutter_fancy_tree_view2.dart';

import '../services/practice_log.dart';

enum PracticeTreeAction {
  addProject('新建项目'),
  addStandalone('新建条目'),
  addItem('添加练习条目'),
  removeFromProject('移出项目'),
  rename('重命名'),
  pin('置顶'),
  archive('归档'),
  restore('恢复'),
  trash('移到回收站'),
  purge('彻底删除');

  const PracticeTreeAction(this.label);
  final String label;
}

typedef PracticeTreeActionHandler =
    void Function(PracticeTreeAction, PracticeProject?, PracticeItem?);

typedef PracticeItemDrag = ({PracticeProject project, PracticeItem item});
typedef PracticeItemDrop =
    void Function(
      PracticeItemDrag source,
      PracticeProject destination,
      PracticeItem? target,
    );

class PracticeTree extends StatefulWidget {
  const PracticeTree({
    super.key,
    required this.data,
    required this.projectId,
    required this.itemId,
    required this.onSelect,
    this.location = PracticeLocation.active,
    this.onSelectAll,
    this.onLocation,
    this.onAction,
    this.onDrop,
  });

  final Future<Map<PracticeProject, List<PracticeItem>>> data;
  final String? projectId, itemId;
  final PracticeLocation location;
  final VoidCallback? onSelectAll;
  final ValueChanged<PracticeLocation>? onLocation;
  final void Function(PracticeProject, PracticeItem?)? onSelect;
  final PracticeTreeActionHandler? onAction;
  final PracticeItemDrop? onDrop;

  @override
  State<PracticeTree> createState() => _PracticeTreeState();
}

class _PracticeTreeState extends State<PracticeTree> {
  final _controller = _PracticeTreeController();
  late var _location = widget.location;

  @override
  void didUpdateWidget(covariant PracticeTree oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.location != oldWidget.location) _location = widget.location;
    if (widget.itemId != null && widget.itemId != oldWidget.itemId) {
      if (widget.projectId case final id?) _controller.reveal(_location, id);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<PracticeTreeAction> _actions(
    PracticeProject? project,
    PracticeItem? item,
  ) {
    if (project?.isQuickStart == true) return [];
    final state = item?.state ?? project?.state;
    if (state == null) {
      return [PracticeTreeAction.addProject, PracticeTreeAction.addStandalone];
    }
    if (state.deleted) {
      return [PracticeTreeAction.restore, PracticeTreeAction.purge];
    }
    if (state.archived) {
      return [PracticeTreeAction.restore, PracticeTreeAction.trash];
    }
    if (project?.state.archived == true) return [];
    return [
      PracticeTreeAction.addItem,
      if (item != null && project!.hasProjectLabel)
        PracticeTreeAction.removeFromProject,
      PracticeTreeAction.rename,
      PracticeTreeAction.pin,
      PracticeTreeAction.archive,
      PracticeTreeAction.trash,
    ];
  }

  String _actionLabel(
    PracticeTreeAction action,
    PracticeProject? project,
    PracticeItem? item,
  ) {
    if (action == PracticeTreeAction.addItem && item != null) return '添加同级条目';
    if (action == PracticeTreeAction.pin &&
        (item?.state ?? project?.state)?.pinned == true) {
      return '取消置顶';
    }
    return action.label;
  }

  Future<void> _menu(
    Offset position,
    PracticeProject? project,
    PracticeItem? item,
  ) async {
    final actions = _actions(project, item);
    if (actions.isEmpty || widget.onAction == null) return;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final action = await showMenu<PracticeTreeAction>(
      context: context,
      popUpAnimationStyle: AnimationStyle.noAnimation,
      position: RelativeRect.fromSize(
        overlay.globalToLocal(position) & Size.zero,
        overlay.size,
      ),
      items: [
        for (final action in actions)
          PopupMenuItem(
            value: action,
            child: Text(_actionLabel(action, project, item)),
          ),
      ],
    );
    if (mounted && action != null) widget.onAction?.call(action, project, item);
  }

  Widget? _actionButton(PracticeProject project, PracticeItem? item) {
    if (widget.onAction == null || _actions(project, item).isEmpty) return null;
    if (item == null && project.state.active) {
      return IconButton(
        tooltip: '添加练习条目',
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.add, size: 18),
        onPressed: () =>
            widget.onAction!(PracticeTreeAction.addItem, project, null),
      );
    }
    return Builder(
      builder: (context) => IconButton(
        tooltip: '管理${item == null ? '项目' : '条目'}',
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.more_horiz, size: 18),
        onPressed: () {
          final button = context.findRenderObject()! as RenderBox;
          final anchor = button.localToGlobal(
            button.size.bottomLeft(Offset.zero),
          );
          _menu(anchor, project, item);
        },
      ),
    );
  }

  Widget _row(PracticeProject project, PracticeItem? item, Widget tile) =>
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: widget.onAction == null
            ? null
            : (details) => _menu(details.globalPosition, project, item),
        child: tile,
      );

  Widget _dropTarget(
    PracticeProject destination,
    PracticeItem? target,
    Widget child,
  ) {
    if (widget.onDrop == null ||
        _location != PracticeLocation.active ||
        destination.isQuickStart ||
        !destination.state.active ||
        target?.state.active == false) {
      return child;
    }
    return DragTarget<PracticeItemDrag>(
      onWillAcceptWithDetails: (details) =>
          target == null ||
          destination.hasProjectLabel ||
          details.data.item.id != target.id,
      onAcceptWithDetails: (details) =>
          widget.onDrop?.call(details.data, destination, target),
      builder: (context, candidates, _) => ColoredBox(
        color: candidates.isEmpty
            ? Colors.transparent
            : Theme.of(context).colorScheme.primaryContainer,
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          for (final (location, label) in const [
            (PracticeLocation.active, '全部'),
            (PracticeLocation.archive, '归档'),
            (PracticeLocation.trash, '回收站'),
          ])
            Expanded(
              child: TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () {
                  setState(() => _location = location);
                  if (location == PracticeLocation.active) {
                    widget.onSelectAll?.call();
                  } else {
                    widget.onLocation?.call(location);
                  }
                },
                child: Text(
                  label,
                  style: TextStyle(
                    fontWeight: location == _location
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                ),
              ),
            ),
        ],
      ),
      const Divider(height: 1),
      Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapUp: widget.onAction == null
              ? null
              : (details) => _menu(details.globalPosition, null, null),
          child: FutureBuilder(
            future: widget.data,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(child: Text('无法读取练习项目'));
              }
              final projects = snapshot.data;
              if (projects == null) {
                return const Center(child: CircularProgressIndicator());
              }
              return _list(projects);
            },
          ),
        ),
      ),
      if (_location == PracticeLocation.active)
        Padding(
          padding: const EdgeInsets.all(8),
          child: MenuAnchor(
            menuChildren: [
              for (final action in const [
                PracticeTreeAction.addStandalone,
                PracticeTreeAction.addProject,
              ])
                MenuItemButton(
                  onPressed: () => widget.onAction?.call(action, null, null),
                  child: Text(action.label),
                ),
            ],
            builder: (context, menu, _) => MouseRegion(
              onEnter: widget.onAction == null ? null : (_) => menu.open(),
              child: TextButton.icon(
                onPressed: widget.onAction == null ? null : () => menu.open(),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('添加'),
              ),
            ),
          ),
        ),
    ],
  );

  Widget _list(Map<PracticeProject, List<PracticeItem>> projects) {
    final roots = <_PracticeNode>[];
    if (_location == PracticeLocation.active &&
        projects.keys.any((project) => project.isQuickStart)) {
      roots.add(
        _PracticeNode(quickStartProject, _location, item: quickStartItem),
      );
    }
    for (final MapEntry(key: project, value: items) in projects.entries) {
      if (project.isQuickStart) continue;
      final location = project.state.location;
      final visible = switch (_location) {
        PracticeLocation.active =>
          location == PracticeLocation.active
              ? items.where((item) => item.state.active)
              : const <PracticeItem>[],
        PracticeLocation.archive =>
          location == PracticeLocation.archive
              ? items.where((item) => !item.state.deleted)
              : location == PracticeLocation.active
              ? items.where((item) => item.state.location == _location)
              : const <PracticeItem>[],
        PracticeLocation.trash =>
          location == PracticeLocation.trash
              ? const <PracticeItem>[]
              : items.where((item) => item.state.deleted),
      };
      if (!project.hasProjectLabel) {
        roots.addAll(
          visible.map((item) => _PracticeNode(project, _location, item: item)),
        );
        continue;
      }
      final ownSection = location == _location;
      if (!ownSection && visible.isEmpty) continue;
      roots.add(
        _PracticeNode(
          project,
          _location,
          initiallyExpanded: widget.projectId == project.id || !ownSection,
          children: [
            for (final item in visible)
              _PracticeNode(project, _location, item: item),
          ],
        ),
      );
    }

    if (roots.isEmpty) {
      return Center(
        child: Text(switch (_location) {
          PracticeLocation.active => '还没有练习项目',
          PracticeLocation.archive => '归档栏为空',
          PracticeLocation.trash => '回收站为空',
        }),
      );
    }
    return _PracticeDirectory(
      roots: roots,
      controller: _controller,
      nodeBuilder: _node,
    );
  }

  Widget _node(BuildContext context, TreeEntry<_PracticeNode> entry) {
    final node = entry.node;
    final project = node.project;
    final item = node.item;
    final ownSection = project.state.location == node.location;
    final selected =
        widget.projectId == project.id && widget.itemId == item?.id;
    final row = TreeIndentation(
      entry: entry,
      guide: IndentGuide.connectingLines(
        indent: 20,
        color:
            Theme.of(context).dividerTheme.color ??
            Theme.of(context).dividerColor,
      ),
      child: _row(
        project,
        item,
        ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 6),
          minLeadingWidth: item == null ? 24 : 16,
          horizontalTitleGap: 4,
          selected: selected && (ownSection || item != null),
          leading: item != null
              ? const Icon(Icons.music_note, size: 16)
              : IconButton(
                  tooltip: entry.isExpanded ? '收起条目' : '展开条目',
                  icon: Icon(
                    entry.isExpanded ? Icons.expand_more : Icons.chevron_right,
                    size: 18,
                  ),
                  onPressed: entry.hasChildren
                      ? () => _controller.toggleExpansion(node)
                      : null,
                ),
          title: _title(
            item?.name ?? project.name,
            item?.state.pinned ?? project.state.pinned,
          ),
          trailing: ownSection || item != null
              ? _actionButton(project, item)
              : null,
          onTap: () {
            if ((ownSection || item != null) && widget.onSelect != null) {
              if (item == null && entry.hasChildren) _controller.expand(node);
              widget.onSelect!(project, item);
            } else if (entry.hasChildren) {
              _controller.toggleExpansion(node);
            }
          },
        ),
      ),
    );
    final target = _dropTarget(project, item, row);
    if (item == null ||
        !item.state.active ||
        !project.state.active ||
        project.isQuickStart ||
        widget.onDrop == null ||
        _location != PracticeLocation.active) {
      return target;
    }
    return Draggable<PracticeItemDrag>(
      data: (project: project, item: item),
      maxSimultaneousDrags: 1,
      feedback: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Text(item.name),
        ),
      ),
      child: target,
    );
  }

  Widget _title(String name, bool pinned) => Row(
    children: [
      if (pinned) const Icon(Icons.push_pin, size: 13),
      Flexible(
        child: Tooltip(
          message: name,
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    ],
  );
}

class _PracticeNode {
  const _PracticeNode(
    this.project,
    this.location, {
    this.item,
    this.children = const [],
    this.initiallyExpanded = false,
  });

  final PracticeProject project;
  final PracticeLocation location;
  final PracticeItem? item;
  final List<_PracticeNode> children;
  final bool initiallyExpanded;
}

class _PracticeTreeController extends TreeController<_PracticeNode> {
  _PracticeTreeController()
    : super(roots: const [], childrenProvider: (node) => node.children);

  final _expanded = <(PracticeLocation, String), bool>{};

  void reveal(PracticeLocation location, String projectId) {
    _expanded[(location, projectId)] = true;
  }

  @override
  bool getExpansionState(_PracticeNode node) =>
      node.item == null &&
      (_expanded[(node.location, node.project.id)] ?? node.initiallyExpanded);

  @override
  void setExpansionState(_PracticeNode node, bool expanded) {
    if (node.item == null) {
      _expanded[(node.location, node.project.id)] = expanded;
    }
  }
}

class _PracticeDirectory extends StatefulWidget {
  const _PracticeDirectory({
    required this.roots,
    required this.controller,
    required this.nodeBuilder,
  });

  final List<_PracticeNode> roots;
  final _PracticeTreeController controller;
  final Widget Function(BuildContext, TreeEntry<_PracticeNode>) nodeBuilder;

  @override
  State<_PracticeDirectory> createState() => _PracticeDirectoryState();
}

class _PracticeDirectoryState extends State<_PracticeDirectory> {
  @override
  void initState() {
    super.initState();
    widget.controller.roots = widget.roots;
  }

  @override
  void didUpdateWidget(covariant _PracticeDirectory oldWidget) {
    super.didUpdateWidget(oldWidget);
    widget.controller.roots = widget.roots;
  }

  @override
  Widget build(BuildContext context) => TreeView<_PracticeNode>(
    treeController: widget.controller,
    nodeBuilder: widget.nodeBuilder,
  );
}
