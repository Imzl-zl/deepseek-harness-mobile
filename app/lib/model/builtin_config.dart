/// DSH 官方内置插件配置的线上视图（`plugin.builtinConfigs` / `plugin.saveBuiltinConfig`）。
///
/// 这里只表达连接器 registry 送来的**显式字段**：手机不读 Schemastery schema，
/// 也不从 schema 猜该有哪些字段。哪些字段上手机由 registry 决定
/// （`connector/src/dsh/builtin-configs.ts`），取舍见 ADR-0415。
library;

/// 一个确切模型路由 `{provider, model}`（DSH `AllowedModelRoute`）。
///
/// 与 `ModelRef` 分开：设置接口只收这两个键，没有推理强度；多带一个字段就可能被
/// host schema 拒掉。`ModelCatalog` 仍用于给选择器提供候选。
class ModelRoute {
  const ModelRoute({required this.provider, required this.model});

  static ModelRoute? fromWire(Object? raw) {
    if (raw is! Map) return null;
    final provider = raw['provider'];
    final model = raw['model'];
    if (provider is! String || provider.isEmpty) return null;
    if (model is! String || model.isEmpty) return null;
    return ModelRoute(provider: provider, model: model);
  }

  final String provider;
  final String model;

  Map<String, Object?> toWire() => {'provider': provider, 'model': model};

  String get key => '$provider\u0000$model';

  @override
  bool operator ==(Object other) =>
      other is ModelRoute && other.provider == provider && other.model == model;

  @override
  int get hashCode => Object.hash(provider, model);

  @override
  String toString() => '$provider/$model';
}

/// `BuiltinFieldView.kind` 的封闭四档。
enum BuiltinFieldKind { number, boolean, modelRoute, modelRouteList }

/// 一个可写的官方内置字段（`BuiltinFieldView`）。
class BuiltinConfigField {
  const BuiltinConfigField({
    required this.key,
    required this.path,
    required this.kind,
    required this.label,
    required this.help,
    this.unit,
    this.min,
    this.max,
    this.step,
    this.value,
    this.defaultValue,
    this.overridden = false,
  });

  static BuiltinConfigField? fromWire(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['key'];
    final path = raw['path'];
    if (key is! String || key.isEmpty) return null;
    if (path is! List || path.isEmpty || path.any((part) => part is! String)) {
      return null;
    }
    final kind = switch (raw['kind']) {
      'number' => BuiltinFieldKind.number,
      'boolean' => BuiltinFieldKind.boolean,
      'modelRoute' => BuiltinFieldKind.modelRoute,
      'modelRouteList' => BuiltinFieldKind.modelRouteList,
      _ => null,
    };
    if (kind == null) return null;
    final label = raw['label'];
    final help = raw['help'];
    final unit = raw['unit'];
    final min = raw['min'];
    final max = raw['max'];
    final step = raw['step'];
    return BuiltinConfigField(
      key: key,
      path: List<String>.unmodifiable(path.cast<String>()),
      kind: kind,
      label: label is String ? label : key,
      help: help is String ? help : '',
      unit: unit is String && unit.isNotEmpty ? unit : null,
      min: min is num ? min : null,
      max: max is num ? max : null,
      step: step is num ? step : null,
      value: raw['value'],
      defaultValue: raw['defaultValue'],
      overridden: raw['overridden'] == true,
    );
  }

  final String key;
  final List<String> path;
  final BuiltinFieldKind kind;
  final String label;
  final String help;
  final String? unit;
  final num? min;
  final num? max;
  final num? step;
  final Object? value;
  final Object? defaultValue;
  final bool overridden;

  num? get numericValue => value is num ? value as num : null;

  bool get booleanValue => value == true;

  ModelRoute? get modelRoute => ModelRoute.fromWire(value);

  List<ModelRoute> get modelRoutes {
    final raw = value;
    if (raw is! List) return const <ModelRoute>[];
    return [for (final item in raw) ?ModelRoute.fromWire(item)];
  }
}

/// 一个配置段（通常对应一个 settings namespace，有独立的 revision）。
class BuiltinConfigSection {
  const BuiltinConfigSection({
    required this.id,
    required this.title,
    this.description,
    required this.ns,
    required this.revision,
    required this.fields,
  });

  static BuiltinConfigSection? fromWire(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final ns = raw['ns'];
    final revision = raw['revision'];
    final fields = raw['fields'];
    if (id is! String || id.isEmpty || ns is! String || ns.isEmpty) return null;
    if (revision is! int || fields is! List) return null;
    final title = raw['title'];
    final description = raw['description'];
    final out = <BuiltinConfigField>[];
    for (final item in fields) {
      final field = BuiltinConfigField.fromWire(item);
      if (field != null) out.add(field);
    }
    return BuiltinConfigSection(
      id: id,
      title: title is String ? title : id,
      description: description is String && description.isNotEmpty
          ? description
          : null,
      ns: ns,
      revision: revision,
      fields: List<BuiltinConfigField>.unmodifiable(out),
    );
  }

  final String id;
  final String title;
  final String? description;
  final String ns;
  final int revision;
  final List<BuiltinConfigField> fields;
}

/// 一组官方内置配置（`BuiltinGroupView`），对应「内置插件配置」里的一行。
class BuiltinConfigGroup {
  const BuiltinConfigGroup({
    required this.id,
    required this.title,
    required this.summary,
    required this.sections,
  });

  static BuiltinConfigGroup? fromWire(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final sections = raw['sections'];
    if (id is! String || id.isEmpty || sections is! List) return null;
    final title = raw['title'];
    final summary = raw['summary'];
    final out = <BuiltinConfigSection>[];
    for (final item in sections) {
      final section = BuiltinConfigSection.fromWire(item);
      if (section != null) out.add(section);
    }
    return BuiltinConfigGroup(
      id: id,
      title: title is String ? title : id,
      summary: summary is String ? summary : '',
      sections: List<BuiltinConfigSection>.unmodifiable(out),
    );
  }

  final String id;
  final String title;
  final String summary;
  final List<BuiltinConfigSection> sections;

  int get fieldCount =>
      sections.fold(0, (count, section) => count + section.fields.length);
}

/// 一次 `plugin.saveBuiltinConfig` 的字段操作：写值或重置为继承值。
class BuiltinConfigOp {
  const BuiltinConfigOp.set({required this.path, required this.value})
    : reset = false;

  const BuiltinConfigOp.reset({required this.path})
    : value = null,
      reset = true;

  final List<String> path;
  final Object? value;
  final bool reset;

  Map<String, Object?> toWire() => {
    'path': path,
    if (reset) 'reset': true,
    if (!reset) 'value': value,
  };
}

/// 数值字段的显示文本：整数不显示 `.0`，没有值就不编（返回空串）。
String configNumberText(Object? value) {
  if (value is! num) return '';
  if (value is int) return '$value';
  if (value == value.roundToDouble()) return value.toInt().toString();
  return '$value';
}
