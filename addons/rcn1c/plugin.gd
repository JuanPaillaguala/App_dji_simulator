@tool
extends EditorPlugin
## Añade la librería Android que lee el RC-N1C al exportar el APK.

var _export_plugin: AndroidExportPlugin


func _enter_tree() -> void:
	_export_plugin = AndroidExportPlugin.new()
	add_export_plugin(_export_plugin)


func _exit_tree() -> void:
	remove_export_plugin(_export_plugin)
	_export_plugin = null


class AndroidExportPlugin extends EditorExportPlugin:
	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _get_android_libraries(platform: EditorExportPlatform, debug: bool) -> PackedStringArray:
		return PackedStringArray(["rcn1c/bin/rcn1c-release.aar"])

	## Android ofrece esta app al conectar el control DJI y le da el permiso del accesorio.
	## (Godot no deja que la librería agregue esto a su actividad, por eso va aquí.)
	func _get_android_manifest_activity_element_contents(platform: EditorExportPlatform, debug: bool) -> String:
		return """            <intent-filter>
                <action android:name="android.hardware.usb.action.USB_ACCESSORY_ATTACHED" />
            </intent-filter>
            <meta-data android:name="android.hardware.usb.action.USB_ACCESSORY_ATTACHED"
                android:resource="@xml/rcn1c_accessory_filter" />"""

	func _get_name() -> String:
		return "Rcn1c"
