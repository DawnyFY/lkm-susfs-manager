"""manifest 覆盖规则：build_module_zip 与所有校验工具共用这一份，避免算法分歧。"""

SKIP_FILES = {".cache.files", ".cache.meta", "customize.sh", "module.prop"}
SKIP_PREFIXES = ("state/",)


def manifest_skip(rel: str) -> bool:
    """随包发布且运行期不变的才进 manifest。

    - customize.sh：安装期产物，装完不在模块目录里；
    - module.prop：description 由 apply.sh 运行时改写；
    - config/ 下只有 *.default（随包默认值）参与，config.ini 与规则 txt 是运行期可改；
    - state/ 与缓存自身一律排除。
    """
    if rel in SKIP_FILES or rel.startswith(SKIP_PREFIXES):
        return True
    if rel.startswith("config/") and not rel.endswith(".default"):
        return True
    return False
