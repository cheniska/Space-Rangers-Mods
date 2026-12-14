#pragma once

class CBitmap;

constexpr wchar_t MissingAssetTexture[] = L":PB:MissingTexture";
constexpr wchar_t MissingAssetModel[] = L":PB:MissingModel";

void CreateMissingAssetBitmap(CBitmap &bitmap, int size);
