package app.openfamily.wear.ui

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.background
import androidx.navigation.NavType
import androidx.navigation.navArgument
import androidx.wear.compose.navigation.currentBackStackEntryAsState
import androidx.wear.compose.navigation.SwipeDismissableNavHost
import androidx.wear.compose.navigation.composable
import androidx.wear.compose.navigation.rememberSwipeDismissableNavController
import app.openfamily.wear.WearViewModel

@Composable
fun WearApp(vm: WearViewModel, requestLocation: () -> Unit) {
    val nav = rememberSwipeDismissableNavController()
    val entry by nav.currentBackStackEntryAsState()
    val sosShown = remember { mutableStateOf(false) }
    // Going back from the SOS screen stops a countdown; leaving the app does not, nor does opening it anew (see SosFlow).
    LaunchedEffect(entry) {
        val route = entry?.destination?.route ?: return@LaunchedEffect
        if (sosShown.value && route != "sos") vm.sos.leave()
        sosShown.value = route == "sos"
    }
    SwipeDismissableNavHost(navController = nav, startDestination = "home", modifier = Modifier.fillMaxSize().background(Color.Black)) {
        composable("home") { HomeScreen(vm) { nav.navigate(it) } }
        composable("people") { PeopleScreen(vm) { nav.navigate("person/$it") } }
        composable("person/{id}", arguments = listOf(navArgument("id") { type = NavType.StringType })) {
            val id = it.arguments?.getString("id").orEmpty()
            PersonScreen(vm, id) { requestLocation(); nav.navigate("compass/$id") }
        }
        composable("compass/{id}", arguments = listOf(navArgument("id") { type = NavType.StringType })) {
            CompassScreen(vm, it.arguments?.getString("id").orEmpty())
        }
        composable("sos") { SosScreen(vm) { nav.popBackStack("home", inclusive = false) } }
        composable("checkin") { CheckInScreen(vm) { nav.popBackStack("home", inclusive = false) } }
        composable("sharing") { SharingScreen(vm) }
        composable("chat") { ChatScreen(vm) }
        composable("alerts") { AlertsScreen(vm) }
    }
    // The app was closed during an SOS: it opens on the countdown or on what became of it, not on home.
    LaunchedEffect(Unit) { if (vm.sos.unsettled) nav.navigate("sos") { launchSingleTop = true } }
}
