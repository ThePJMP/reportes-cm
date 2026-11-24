// The clusters plugin expects a global `L`; this module is imported before it.
import L from "../vendor/leaflet"
window.L = L
export default L
