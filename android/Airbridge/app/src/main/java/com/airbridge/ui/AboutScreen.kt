package com.airbridge.ui

import android.content.Intent
import androidx.core.net.toUri
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.BugReport
import androidx.compose.material.icons.rounded.Code
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.SmartToy
import androidx.compose.material.icons.rounded.SystemUpdate
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.ui.graphics.Color
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.edit
import androidx.compose.runtime.mutableIntStateOf
import android.widget.Toast
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.airbridge.R
import com.airbridge.update.UpdateChecker



@Composable
fun AboutScreen(onBack: () -> Unit = {}) {
    TopBarScreen(
        title = stringResource(R.string.nav_about),
        navigationIcon = { BackButton(onBack) }
    ) { topInset ->
        AboutContent(topInset = topInset)
    }
}

@Composable
private fun AboutContent(modifier: Modifier = Modifier, topInset: Dp = 0.dp) {
    val context = LocalContext.current

    val scrollState = rememberScrollState()
    ScrollLimitHaptics(scrollState)
    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(scrollState)
            .padding(horizontal = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        // No section title here; the logo starts where a first card would.
        Spacer(modifier = Modifier.height(topInset + 16.dp))

        // Mark, name and description on a card, like every other block of
        // text in the app, instead of grey text straight on the grey page.
        PageCard(modifier = Modifier.fillMaxWidth()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 24.dp, vertical = 28.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                // The app mark as on the launcher icon: the green A-frame bridge.
                Image(
                    painter = painterResource(R.drawable.ic_app_logo),
                    contentDescription = stringResource(R.string.app_name),
                    modifier = Modifier.size(112.dp)
                )
                Spacer(modifier = Modifier.height(16.dp))
                Text(
                    text = stringResource(R.string.app_name),
                    style = MaterialTheme.typography.headlineSmallEmphasized,
                    color = MaterialTheme.colorScheme.onSurface
                )
                Spacer(modifier = Modifier.height(8.dp))
                Text(
                    text = stringResource(R.string.about_description),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center
                )
            }
        }

        Spacer(modifier = Modifier.height(12.dp))

        // Credits card
        PageCard(modifier = Modifier.fillMaxWidth()) {
            Column {
                // Author — clickable to GitHub profile
                ListItem(
                    contentPadding = CardRowPadding,
                    leadingContent = {
                        Image(
                            painter = painterResource(R.drawable.logo_negative),
                            contentDescription = null,
                            modifier = Modifier
                                .size(40.dp)
                                .clip(CircleShape),
                            contentScale = ContentScale.Crop
                        )
                    },
                    overlineContent = { Text(stringResource(R.string.about_created_by), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant) },
                    content = { Text(stringResource(R.string.about_author)) },
                    trailingContent = {
                        Icon(
                            Icons.AutoMirrored.Rounded.OpenInNew,
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    },
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    modifier = Modifier.clickable {
                        context.startActivity(
                            Intent(Intent.ACTION_VIEW, "https://github.com/negativepl".toUri())
                        )
                    }
                )

                // The Claude crew — a wink at how this app actually gets built:
                // each model listed with the job it does around here.
                val team = listOf(
                    Triple("Claude Fable 5.2", R.string.about_role_manager, null),
                    Triple("Claude Opus 5.5", R.string.about_role_foreman, null),
                    Triple("Claude Sonnet 5.5", R.string.about_role_engineer, null),
                    Triple("Claude Haiku 5.5", R.string.about_role_intern, null)
                )
                team.forEach { (name, roleRes, noteRes) ->
                    ListItem(
                        contentPadding = CardRowPadding,
                        leadingContent = {
                            Image(
                                painter = painterResource(R.drawable.logo_claude),
                                contentDescription = null,
                                modifier = Modifier
                                    .size(40.dp)
                                    .clip(CircleShape),
                                contentScale = ContentScale.Fit
                            )
                        },
                        overlineContent = { Text(stringResource(roleRes), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant) },
                        content = { Text(name) },
                        supportingContent = noteRes?.let { { Text(stringResource(it)) } },
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent)
                    )
                }
            }
        }

        Spacer(modifier = Modifier.height(12.dp))

        var checkUpdateTrigger by remember { mutableStateOf(false) }

        // Links card
        PageCard(modifier = Modifier.fillMaxWidth()) {
            Column {
                // Check for updates — opens the changelog/download sheet.
                val updatesAvailable = UpdateChecker.IS_AVAILABLE
                val disabledAlpha = 0.38f
                // Hidden, not greyed out, while the update server is offline.
                if (updatesAvailable) ListItem(
                    contentPadding = CardRowPadding,
                    leadingContent = {
                        Icon(
                            Icons.Rounded.SystemUpdate,
                            contentDescription = null,
                            modifier = Modifier.size(22.dp),
                            tint = MaterialTheme.colorScheme.primary
                        )
                    },
                    content = { Text(stringResource(R.string.update_check)) },
                    supportingContent = if (updatesAvailable) null else {
                        { Text(stringResource(R.string.update_unavailable)) }
                    },
                    trailingContent = {
                        Icon(
                            Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    },
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    modifier = if (updatesAvailable) Modifier.clickable { checkUpdateTrigger = true } else Modifier.alpha(disabledAlpha)
                )

                // Source code
                ListItem(
                    contentPadding = CardRowPadding,
                    leadingContent = {
                        Icon(
                            painter = painterResource(R.drawable.ic_github),
                            contentDescription = null,
                            modifier = Modifier.size(22.dp),
                            tint = MaterialTheme.colorScheme.primary
                        )
                    },
                    content = { Text(stringResource(R.string.about_source_code)) },
                    trailingContent = {
                        Icon(
                            Icons.AutoMirrored.Rounded.OpenInNew,
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    },
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    modifier = Modifier.clickable {
                        context.startActivity(
                            Intent(Intent.ACTION_VIEW, "https://github.com/negativepl/airbridge".toUri())
                        )
                    }
                )

                // Report issue
                ListItem(
                    contentPadding = CardRowPadding,
                    leadingContent = {
                        Icon(
                            Icons.Rounded.BugReport,
                            contentDescription = null,
                            modifier = Modifier.size(22.dp),
                            tint = MaterialTheme.colorScheme.primary
                        )
                    },
                    content = { Text(stringResource(R.string.about_report_issue)) },
                    trailingContent = {
                        Icon(
                            Icons.AutoMirrored.Rounded.OpenInNew,
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    },
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    modifier = Modifier.clickable {
                        context.startActivity(
                            Intent(Intent.ACTION_VIEW, "https://github.com/negativepl/airbridge/issues".toUri())
                        )
                    }
                )
            }
        }

        com.airbridge.update.UpdateFlowHost(
            trigger = checkUpdateTrigger,
            onDone = { checkUpdateTrigger = false }
        )

        Spacer(modifier = Modifier.height(20.dp))

        // License
        Text(
            text = stringResource(R.string.about_open_source),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Text(
            text = stringResource(R.string.about_license),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.outline
        )

        // Version centred under the licence: in a bottom corner the rounded
        // screen clipped it. Seven taps unlock the Diagnostics section in
        // Settings (the Android developer-options gesture).
        val prefs = remember { context.getSharedPreferences("airbridge_prefs", android.content.Context.MODE_PRIVATE) }
        var versionTaps by remember { mutableIntStateOf(0) }
        val alreadyUnlockedMsg = stringResource(R.string.diagnostics_already_unlocked)
        val unlockedMsg = stringResource(R.string.diagnostics_unlocked)
        val tapsToGoMsgs = (1..3).associateWith { pluralStringResource(R.plurals.diagnostics_taps_to_go, it, it) }
        // One toast at a time: cancel the previous before showing the next, or the
        // countdown queues up and lags behind the taps.
        var tapToast by remember { mutableStateOf<Toast?>(null) }
        val showToast: (String) -> Unit = { text ->
            tapToast?.cancel()
            tapToast = Toast.makeText(context, text, Toast.LENGTH_SHORT).also { it.show() }
        }
        Text(
            text = "v${context.packageManager.getPackageInfo(context.packageName, 0).versionName}",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.outline,
            modifier = Modifier
                .clickable(interactionSource = null, indication = null) {
                    if (prefs.getBoolean(DIAGNOSTICS_UNLOCKED_KEY, false)) {
                        showToast(alreadyUnlockedMsg)
                        return@clickable
                    }
                    versionTaps += 1
                    val left = 7 - versionTaps
                    when {
                        left <= 0 -> {
                            prefs.edit { putBoolean(DIAGNOSTICS_UNLOCKED_KEY, true) }
                            versionTaps = 0
                            showToast(unlockedMsg)
                        }
                        left <= 3 -> showToast(tapsToGoMsgs.getValue(left))
                    }
                }
                // A comfortable tap target around the short label.
                .padding(horizontal = 16.dp, vertical = 8.dp)
        )

        Spacer(modifier = Modifier.height(24.dp))
    }
}
