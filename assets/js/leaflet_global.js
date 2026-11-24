// El plugin de clusters espera `L` global; este módulo se importa antes que él.
import L from "../vendor/leaflet"
window.L = L
export default L
