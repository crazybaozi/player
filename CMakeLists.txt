cmake_minimum_required(VERSION 3.16)

project(AsterPlayerPrototype LANGUAGES CXX)

if(APPLE)
    enable_language(OBJCXX)
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Quick QuickControls2 Multimedia Test)

qt_standard_project_setup()

qt_add_executable(aster_player
    main.cpp
    whispertranscriber.cpp
    whispertranscriber.h
)

if(APPLE)
    target_sources(aster_player
        PRIVATE
            macoswindow.h
            macoswindow.mm
    )

    find_library(APPKIT_FRAMEWORK AppKit REQUIRED)
endif()

qt_add_qml_module(aster_player
    URI AsterPlayer
    VERSION 1.0
    QML_FILES
        qml/Main.qml
)

target_link_libraries(aster_player
    PRIVATE
        Qt6::Quick
        Qt6::QuickControls2
        Qt6::Multimedia
        $<$<BOOL:${APPLE}>:${APPKIT_FRAMEWORK}>
)

include(CTest)
if(BUILD_TESTING)
    add_executable(whispertranscriber_test
        tests/whispertranscriber_test.cpp
        whispertranscriber.cpp
        whispertranscriber.h
    )
    target_include_directories(whispertranscriber_test PRIVATE "${CMAKE_SOURCE_DIR}")
    target_link_libraries(whispertranscriber_test
        PRIVATE
            Qt6::Core
            Qt6::Test
    )

    add_test(
        NAME whispertranscriber_unit
        COMMAND whispertranscriber_test
    )

endif()
