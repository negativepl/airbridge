package com.airbridge.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.airbridge.R

/**
 * Every permission AirBridge uses, the same list the onboarding shows, reachable
 * from Settings at any time. A missing one asks again (or opens the system
 * settings once Android stops asking); a granted one opens the app's system
 * settings, where it can be withdrawn.
 */
@Composable
fun PermissionsScreen(onBack: () -> Unit = {}) {
    TopBarScreen(
        title = stringResource(R.string.settings_permissions),
        navigationIcon = { BackButton(onBack) }
    ) { topInset ->
        val context = LocalContext.current
        val lists = rememberPermissionLists()
        val scrollState = rememberScrollState()
        ScrollLimitHaptics(scrollState)
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(scrollState)
                .padding(horizontal = 16.dp)
        ) {
            Spacer(modifier = Modifier.height(topInset + 16.dp))
            PermissionGroup(
                header = stringResource(R.string.onboarding_perm_essential_header),
                entries = lists.essential,
                onGrantedClick = { openAppSettings(context) }
            )
            Spacer(modifier = Modifier.height(12.dp))
            PermissionGroup(
                header = stringResource(R.string.onboarding_perm_optional_header),
                entries = lists.optional,
                onGrantedClick = { openAppSettings(context) }
            )
            Spacer(modifier = Modifier.height(32.dp))
        }
    }
}
