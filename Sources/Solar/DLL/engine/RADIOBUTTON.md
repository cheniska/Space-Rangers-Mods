# RadioButtonCheck — скриптовый доступ к RadioGroup (2026-10-25)

Нативная функция SolEngine (`entity\ui_radiobutton.pas`). Хуков нет — только запись в реестр скрипт-функций; без вызова из скрипта игра ванильная.

```
sel = RadioButtonCheck(form, path);          // имя отмеченного пункта, '' если ничего не отмечено
sel = RadioButtonCheck(form, path, item);    // сначала отметить пункт item, затем вернуть отмеченный
```

- `form`, `path` — как в `UICheckElement` (`''` = самый внутренний открытый экран, т.е. открытая кастомная форма; путь `Panel:Group` или просто `Group`).
- `item` не совпал ни с одним пунктом → вся группа снимается. Колбэк выбора группы при установке из скрипта НЕ вызывается (как `UICheckElement … IsDown` со значением).
- Нет формы / элемента, элемент не `RadioGroup`, нет символов → возвращает `''` и пишет одну строку в SolHook.log (канал `RadioButton`); исключений в VM не бросает.
- События «выбор изменён» нет — опрашивать в шаге формы/ActCode. (Хук на `TRadioGroupGI.ItemClick` 0x4A8058-соседа можно добавить, если понадобится.)

## Блок формы (по исходнику `GI_RadioGroup.LoadFromBlock`, в игре не проверено)

```
RadioGroup ^{
    Name=Difficulty
    Pos=100,100,5
    RadioButton ^{            // имя пункта = позиция X,Y внутри группы
        Easy=0,0
        Hard=0,24
    }
    Checked=Easy
    // картинки: <ConfigPath>.IUnchecked и <ConfigPath>.IChecked (ConfigPath задаёт Style/путь элемента)
}
```

## Как устроено
Пункт = два `TTransImageGI` с одним именем: `UserValue` 0 (снят) и 1 (отмечен). `SelectItem(name)` включает «отмеченную» картинку выбранного и «снятую» остальных. Отмеченный пункт = дочерний элемент с `UserValue=1` и `Active` (`gi_tree.GiRadioChecked`).
Символы: `TRadioGroupGI` (VMT 4A7CF4), `TRadioGroupGI.SelectItem` 4A8058, `F_FindMessageLoop` 7A4A64, `F_GetInnermostScreenLoop` 7B0708, `F_VarSetStr` 46142C (сборка O+ 2026-10-06, TDS 6AC53B97).
Тест: `selftest\sz_test.lpr` (синтетическое дерево); в игре не проверено.
