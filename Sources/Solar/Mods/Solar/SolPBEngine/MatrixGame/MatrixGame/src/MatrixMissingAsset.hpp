#pragma once

#include "MissingAsset.hpp"

void ReportMissingBattleAsset(const wchar_t *kind, const wchar_t *path, const wchar_t *replacement);
bool ReadMissingBattleAssetNotice(CWStr &message);
CWStr ResolveBattleTexture(const CWStr &name, bool optional = false);
