package com.ferb.app.ui

import com.ferb.design.verticalScrollWithBar

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.Sheet
import com.ferb.app.UiState
import com.ferb.app.model.MacSettings
import com.ferb.app.model.SettingKind
import com.ferb.app.model.SettingRow
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.components.CardRow
import com.ferb.design.components.Divide
import com.ferb.design.components.Opens
import com.ferb.design.components.PhoneSwitch
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.RowIcon
import com.ferb.design.components.Sheet as SheetFrame
import com.ferb.design.components.SheetTitle
import com.ferb.design.screens.PhoneInsets

/**
 * FERB's settings from the phone (phonemore.sheet.settings; PHN-404, PHN-133): while read, the words with the spinner and
 * rows in their shape; if they can't be read, a red line with Try again in the sheet; then the switch with its spinner
 * while it saves and "Saved" under it after, the two lists as they are, "How long FERB keeps records" and its day
 * counts (each opening its editor), and the footnote. The title stays; the rows scroll under a soft fade.
 */
@Composable
fun SettingsSheet(vm: FerbViewModel, ui: UiState, insets: PhoneInsets, close: () -> Unit) {
    val title = stringResource(R.string.settings_title)
    val rows = ui.settings
    val unread = ui.said?.takeIf { it.at == com.ferb.app.SheetSaid.SETTINGS }?.note
    when {
        rows == null && unread != null -> com.ferb.design.components.PaperSheet(title, insets.bottom, close) {
            com.ferb.design.components.PaperProblem(noteText(unread), action = stringResource(R.string.try_again),
                phase = if ("settings" in ui.busy) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.conn_trying))
                    else com.ferb.design.components.ActionPhase.Idle,
                onAction = { vm.openSettings() })
        }
        rows == null -> com.ferb.design.components.PaperSheet(title, insets.bottom, close) {
            com.ferb.design.components.PaperLoader(stringResource(R.string.settings_loading))
            com.ferb.design.components.PaperSkeletonRows(listOf(150, 120, 170, 110, 140), circle = 24.dp, gap = 14.dp, rowGap = 18.dp,
                Modifier.padding(vertical = 8.dp))
        }
        else -> com.ferb.design.components.LongSheet(title, insets.bottom, insets.top + 72.dp, close) {
            com.ferb.design.components.RowStack(rows.filter { it.spec.kind != SettingKind.DAYS }.map { r -> @Composable { SettingLine(vm, ui, r) } })
            val days = rows.filter { it.spec.kind == SettingKind.DAYS }
            if (days.isNotEmpty()) {
                PhoneText(stringResource(R.string.settings_how_long), com.ferb.design.PhoneInk.LABEL, com.ferb.design.PhoneTone.onPaperDim,
                    Modifier.fillMaxWidth().padding(top = 8.dp).semantics { heading() })
                com.ferb.design.components.RowStack(days.map { r -> @Composable { SettingLine(vm, ui, r) } })
            }
            PhoneText(stringResource(R.string.settings_note), com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperFaint)
        }
    }
}

@Composable
private fun SettingLine(vm: FerbViewModel, ui: UiState, r: SettingRow) {
    val title = stringResource(r.spec.title)
    val busy = "setting:${r.spec.key}" in ui.busy
    when (r.spec.kind) {
        SettingKind.SWITCH -> Column {
            com.ferb.design.components.SwitchRow(title, null, FerbIcons.eye, r.on, { on -> vm.setSwitch(r.spec.key, on) }, busy = busy)
            if (ui.said?.at == com.ferb.app.SheetSaid.SAVED + r.spec.key) {
                com.ferb.design.components.PaperSaved(noteText(ui.said.note), Modifier.padding(start = 40.dp, bottom = 10.dp))
            }
        }
        SettingKind.LIST -> com.ferb.design.components.WrapRow(title, detail = r.items.joinToString(", ").ifEmpty { stringResource(R.string.set_none) },
            icon = FerbIcons.lock, trailing = null)
        // Sheets.swift ValueRow: the days rows line up with the rows above them (40 in), the value and the chevron
        SettingKind.DAYS -> com.ferb.design.components.WrapRow(title, Modifier.padding(start = 40.dp),
            onClick = if (busy) null else ({ vm.show(Sheet.Days(r.spec.key)) }),
            trailing = { com.ferb.design.components.PaperOpens(r.days?.let { stringResource(R.string.set_days_value, it) }) })
    }
}

/**
 * One day count (phonemore.sheet.settings · Days, Days: saving, Days: not a number): typed, then saved after one
 * fingerprint; Cancel and Save side by side, Save becoming "Saving"; a wrong number in red under the field.
 */
@Composable
fun DaysSheet(vm: FerbViewModel, ui: UiState, key: String, insets: PhoneInsets) {
    val row = ui.settings?.firstOrNull { it.spec.key == key } ?: return
    val spec = MacSettings.spec(key) ?: return
    var text by remember(key) { mutableStateOf(row.days?.toString().orEmpty()) }
    val back = { vm.show(Sheet.Settings) }
    val saving = "setting:$key" in ui.busy
    val problem = ui.said?.takeIf { it.at == com.ferb.app.SheetSaid.DAYS }?.note
    Plain(stringResource(spec.title), stringResource(R.string.set_days_text), insets, if (saving) null else back) {
        com.ferb.design.components.PaperField(text, { t -> text = t.filter(Char::isDigit).take(5) }, stringResource(R.string.set_days_hint),
            problem = problem?.let { noteText(it) }, keyboard = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done))
        androidx.compose.foundation.layout.Row(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
            Pill(stringResource(R.string.cancel), Modifier.weight(1f), PillKind.GREY, onClick = if (saving) null else back)
            Pill(stringResource(R.string.set_days_save), Modifier.weight(1f),
                phase = if (saving) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.set_days_saving)) else com.ferb.design.components.ActionPhase.Idle,
                onClick = if (text.isBlank()) null else ({ vm.setDays(key, text) }))
        }
    }
}

/** ProfileSheet's rows reach the sheet's edges: the sheet's padding, given back. */
internal fun Modifier.outset(by: Dp): Modifier = layout { measurable, constraints ->
    val extra = by.roundToPx() * 2
    val p = measurable.measure(constraints.copy(minWidth = constraints.minWidth + extra, maxWidth = constraints.maxWidth + extra))
    layout(p.width - extra, p.height) { p.place(-by.roundToPx(), 0) }
}
