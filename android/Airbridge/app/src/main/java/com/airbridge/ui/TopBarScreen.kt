package com.airbridge.ui

import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.IconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.ui.res.stringResource
import com.airbridge.R

/**
 * A full screen with a stock top app bar: the bar is pinned and takes the
 * scrolled container colour once content runs under it. Content receives the
 * bar height as [topInset] so it can reserve that space itself.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TopBarScreen(
    title: String,
    navigationIcon: @Composable () -> Unit = {},
    actions: @Composable RowScope.() -> Unit = {},
    content: @Composable (topInset: Dp) -> Unit,
) {
    val scrollBehavior = TopAppBarDefaults.pinnedScrollBehavior()
    Scaffold(
        containerColor = MaterialTheme.colorScheme.pageBackground,
        modifier = Modifier.fillMaxSize().nestedScroll(scrollBehavior.nestedScrollConnection),
        topBar = {
            TopAppBar(
                title = { Text(title, style = MaterialTheme.typography.headlineMedium, color = MaterialTheme.colorScheme.pageTitleColor) },
                navigationIcon = navigationIcon,
                actions = actions,
                // The bar stays the page colour under scrolled content, as on the
                // tabs, so the round back button keeps its own container.
                colors = pageTopAppBarColors(tintWhenScrolled = false),
                expandedHeight = 72.dp,
                scrollBehavior = scrollBehavior,
            )
        }
    ) { innerPadding ->
        content(innerPadding.calculateTopPadding())
    }
}

/**
 * Back as a plain icon button (no container: a filled circle beside the title
 * read as a stray blob), with the stock press morph. Used by Settings, About
 * and the Mac folders on the Files tab.
 */
@Composable
fun BackButton(onBack: () -> Unit) {
    IconButton(onClick = onBack, shapes = IconButtonDefaults.shapes()) {
        Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = stringResource(R.string.nav_back))
    }
}
